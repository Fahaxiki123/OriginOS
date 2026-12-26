using System.Buffers.Binary;
using static ReaderChecks;

internal static class ReaderChecks
{
    public static void Must(bool ok,string message)
    {
        if(!ok)throw new ValidationError(message);
    }
    public static int U16(byte[] b,int i)=>BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan(i,2));
    public static uint U32(byte[] b,int i)=>BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan(i,4));
    public static long I64(byte[] b,int i)=>BinaryPrimitives.ReadInt64LittleEndian(b.AsSpan(i,8));
    public static ulong U64(byte[] b,int i)=>BinaryPrimitives.ReadUInt64LittleEndian(b.AsSpan(i,8));
    public static void Put32(byte[] b,int i,uint x)=>BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(i,4),x);
    public static void Put64(byte[] b,int i,long x)=>BinaryPrimitives.WriteInt64LittleEndian(b.AsSpan(i,8),x);
    public static void Put16(byte[] b,int i,int x)=>BinaryPrimitives.WriteUInt16LittleEndian(b.AsSpan(i,2),(ushort)x);
    public static byte[] ReadAt(Stream s,long pos,int count)
    {
        Must(pos>=0 && pos<=s.Length && count>=0 && count<=s.Length-pos && count<=8<<20,"Out-of-range read");
        byte[] result=new byte[count];
        s.Position=pos;
        s.ReadExactly(result);
        return result;
    }
}
internal sealed class ValidationError(string message):Exception(message);

// Read-only subset of https://www.qemu.org/docs/master/interop/qcow2.html.
// No backing files, host paths, encrypted image, external data, extended L2, compressed clusters,
// snapshots, stale refcounts or repair mode. Unallocated guest sectors read as zero.
internal sealed class Qcow2:Stream
{
    const ulong Copy=1UL<<63, PhysicalMask=0x00ff_ffff_ffff_fe00UL;
    const int Cluster=1<<16, Entries=Cluster/8;
    readonly Stream file;
    readonly long[] l1;
    readonly Dictionary<int,byte[]> tables=[];
    long pos;
    static uint B32(byte[] b,int i)=>BinaryPrimitives.ReadUInt32BigEndian(b.AsSpan(i,4));
    static ulong B64(byte[] b,int i)=>BinaryPrimitives.ReadUInt64BigEndian(b.AsSpan(i,8));
    public Qcow2(Stream input,bool sample=false)
    {
        file=input;
        Must(input.CanRead&&!input.CanWrite&&input.CanSeek,"Expected a seekable read-only input.");
        byte[] h=ReadAt(file,0,112);
        Must(B32(h,0)==0x514649fb && B32(h,4)==3 && B32(h,20)==16,"Expected QCOW2 v3, cluster size 64 KiB.");
        Must(B64(h,8)==0 && B32(h,16)==0 && B32(h,32)==0 && B32(h,60)==0 && B64(h,64)==0,"Backed, encrypted or snapshot image rejected.");
        Must(B64(h,72)==0 && (B64(h,80)&~1UL)==0 && B64(h,88)==0 && B32(h,96)==4 && B32(h,100) is >=104 and <=65536,"Unexpected QCOW2 flags. Power off the guest completely first.");
        Length=(long)B64(h,24);
        Must(!sample?Length==(96L<<30):Length is >=64L<<20 and <=256L<<20,"Unexpected virtual disk capacity.");
        int count=(int)B32(h,36);
        Must(count==(Length+Cluster*Entries-1)/(Cluster*Entries),"Invalid QCOW2 L1 length.");
        long offset=(long)B64(h,40);
        CheckOffset(offset);
        var raw=ReadAt(file,offset,count*8);
        l1=new long[count];
        for(int i=0;i<count;i++){
            ulong v=B64(raw,i*8);
            Must((v&~(Copy|PhysicalMask))==0,"Unsupported L1 entry.");
            long physical=(long)(v&PhysicalMask);
            if(physical!=0)CheckOffset(physical);
            l1[i]=physical;
        }
    }
    void CheckOffset(long n)=>Must(n>=Cluster && n%Cluster==0 && n<=file.Length-Cluster,"Truncated or misaligned QCOW2 cluster.");
    long Lookup(long address)
    {
        int high=(int)(address/(Cluster*Entries));
        if(l1[high]==0)return 0;
        if(!tables.TryGetValue(high,out var table))
            tables.Add(high,table=ReadAt(file,l1[high],Cluster));
        ulong v=B64(table,(int)((address/Cluster)%Entries)*8);
        Must((v&~(Copy|PhysicalMask|1UL))==0,"Unsupported L2 entry or compressed block.");
        long physical=(long)(v&PhysicalMask);
        if(physical!=0)CheckOffset(physical);
        return (v&1)!=0?0:physical;
    }
    public override int Read(Span<byte> buffer)
    {
        int done=0;
        while(done<buffer.Length && pos<Length)
        {
            int skip=(int)(pos%Cluster);
            int length=(int)Math.Min(Math.Min(buffer.Length-done,Cluster-skip),Length-pos);
            long physical=Lookup(pos);
            var chunk=buffer.Slice(done,length);
            if(physical==0)chunk.Clear();
            else {file.Position=physical+skip;file.ReadExactly(chunk);}
            done+=length;pos+=length;
        }
        return done;
    }
    public override int Read(byte[] buffer,int offset,int count)=>Read(buffer.AsSpan(offset,count));
    public override long Length{get;}
    public override bool CanRead=>true;
    public override bool CanWrite=>false;
    public override bool CanSeek=>true;
    public override long Position{
        get=>pos;
        set{Must(value>=0 && value<=Length,"Guest seek beyond disk.");pos=value;}
    }
    public override long Seek(long offset,SeekOrigin origin)
    {
        Position=origin switch{SeekOrigin.Begin=>offset,SeekOrigin.Current=>pos+offset,SeekOrigin.End=>Length+offset,_=>throw new ArgumentOutOfRangeException(nameof(origin))};
        return Position;
    }
    public override void Flush(){}
    public override void Write(byte[] buffer,int offset,int count)=>throw new NotSupportedException();
    public override void SetLength(long length)=>throw new NotSupportedException();
}

internal static class Gpt
{
    public static readonly Guid Efi=new("c12a7328-f81f-11d2-ba4b-00a0c93ec93b");
    public static readonly Guid Msr=new("e3c9e316-0b5c-4db8-817d-f92df00215ae");
    public static readonly Guid Basic=new("ebd0a0a2-b9e5-4433-87c0-68b6b72699c7");
    public static readonly Guid Recovery=new("de94bba4-06d1-4d40-a16a-bfd50179d6ac");
    public static uint Crc(ReadOnlySpan<byte> data)
    {
        uint value=uint.MaxValue;
        foreach(byte b in data){
            value^=b;
            for(int i=0;i<8;i++)value=(value>>1)^((value&1)==1?0xedb88320u:0);
        }
        return ~value;
    }
    public static (long Start,long Size) Windows(Stream disk,bool sample=false)
    {
        long last=disk.Length/512-1;
        var protective=ReadAt(disk,0,512);
        Must(U16(protective,510)==0xaa55 && protective[450]==0xee,"Missing protective MBR.");
        (byte[] Data,Guid Id,long First,long Last) Table(long lba)
        {
            var h=ReadAt(disk,lba*512,512);
            Must(h.AsSpan(0,8).SequenceEqual("EFI PART"u8) && U32(h,8)==0x10000,"Missing GPT.");
            int length=(int)U32(h,12);
            Must(length is >=92 and <=512 && I64(h,24)==lba && I64(h,32)==(lba==1?last:1),"Invalid GPT header.");
            uint expected=U32(h,16);
            Put32(h,16,0);
            Must(Crc(h.AsSpan(0,length))==expected,"Invalid GPT header CRC.");
            int count=(int)U32(h,80);
            Must(count==128 && U32(h,84)==128 && I64(h,72)==(lba==1?2:last-32),"Unexpected GPT table layout.");
            long firstUsable=I64(h,40),lastUsable=I64(h,48);
            Must(firstUsable>=34 && lastUsable<=last-33 && firstUsable<lastUsable,"Invalid GPT bounds.");
            var data=ReadAt(disk,I64(h,72)*512,count*128);
            Must(Crc(data)==U32(h,88),"Invalid GPT array CRC.");
            return (data,new Guid(h.AsSpan(56,16)),firstUsable,lastUsable);
        }
        var a=Table(1);var b=Table(last);
        Must(a.Data.AsSpan().SequenceEqual(b.Data)&&a.Id==b.Id&&a.First==b.First&&a.Last==b.Last,"Primary and backup GPT disagree.");
        var parts=new List<(Guid Type,long First,long Last)>();
        for(int o=0;o<a.Data.Length;o+=128){
            Guid type=new(a.Data.AsSpan(o,16));
            if(type==Guid.Empty)continue;
            long begin=I64(a.Data,o+32),end=I64(a.Data,o+40);
            Must(begin>=a.First && end>=begin && end<=a.Last && !parts.Any(p=>begin<=p.Last&&end>=p.First),"Partition overlap or invalid bounds.");
            parts.Add((type,begin,end));
        }
        Must(parts.Count==4&&parts.Count(p=>p.Type==Msr)==1&&parts.Count(p=>p.Type==Efi)==1&&parts.All(p=>p.Type==Msr||p.Type==Efi||p.Type==Basic||p.Type==Recovery),"Unexpected GPT partition set.");
        var found=parts.Where(p=>p.Type==Basic && p.Last-p.First+1>(sample?96L<<11:80L<<21)).ToArray();
        Must(found.Length==1,"Expected one large Windows data partition.");
        return (found[0].First*512,(found[0].Last-found[0].First+1)*512);
    }
}

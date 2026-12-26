using System.Text;
using static ReaderChecks;

// Independent read-only path for volumes that DiscUtils cannot open. Follows only the NTFS
// metadata needed to reach the root I30, FahaTest I30, and a prescribed set of report files.
// No directory-wide MFT scan, journal replay, deleted files, named streams or external paths.
internal sealed class NtfsIndex
{
    readonly Stream volume;
    readonly int cluster,recordSize,indexSize;
    readonly Mapping mft;
    const ulong RecordMask=0x0000ffffffffffff;
    readonly record struct Extent(long Logical,long Length,long Physical);
    readonly record struct Attr(uint Type,string Name,int Id,int Flags,bool Remote,byte[] Data,int Start,int Length)
    {
        public byte[] Resident()
        {
            Must(!Remote && Length>=24,"Expected resident NTFS metadata.");
            int off=U16(Data,Start+20),len=(int)U32(Data,Start+16);
            Must(off>=24 && off+len<=Length,"Invalid NTFS resident attribute.");
            return Data.AsSpan(Start+off,len).ToArray();
        }
    }
    sealed record Entry(ulong Reference,string Name);
    sealed class Mapping
    {
        readonly Stream stream;
        readonly List<Extent> ranges=[];
        readonly byte[]? resident;
        readonly int cluster;
        public long Length{get;}
        public Mapping(Stream data,int size,Attr first)
        {
            stream=data;cluster=size;
            if(!first.Remote){resident=first.Resident();Length=resident.Length;return;}
            Must(first.Length>=64,"Invalid NTFS file mapping.");
            Length=I64(first.Data,first.Start+48);
            Must(Length>=0 && Length<=stream.Length,"Invalid NTFS data length.");
            Add(first);
        }
        public void Add(Attr a)
        {
            Must(a.Remote && a.Length>=64 && a.Flags==0,"Compressed, sparse or encrypted NTFS stream.");
            int offset=a.Start+U16(a.Data,a.Start+32),limit=a.Start+a.Length;
            Must(offset>=a.Start+64 && offset<limit,"Invalid NTFS mapping offset.");
            long first=I64(a.Data,a.Start+16)*cluster,last=(I64(a.Data,a.Start+24)+1)*cluster;
            Must(first>=0 && last>first && last<=stream.Length,"Invalid NTFS extents.");
            Must(first==(ranges.Count==0?0:ranges[^1].Logical+ranges[^1].Length),"Fragmented NTFS run list is incomplete.");
            long physical=0,logical=first;
            while(offset<limit && a.Data[offset]!=0)
            {
                int sizes=a.Data[offset++],n=sizes&15,k=sizes>>4;
                Must(n is >=1 and <=7 && k is >=1 and <=7 && offset+n+k<=limit,"Unsupported NTFS data run.");
                long count=0;
                for(int j=0;j<n;j++)count|=(long)a.Data[offset+j]<<(8*j);
                offset+=n;
                long delta=(a.Data[offset+k-1]&128)!=0?-1:0;
                for(int j=k-1;j>=0;j--)delta=(delta<<8)|a.Data[offset+j];
                offset+=k;
                long bytes=count*cluster;
                physical+=delta*cluster;
                Must(bytes>0 && physical>0 && physical<=stream.Length-bytes && logical+bytes<=last,"Invalid NTFS run bounds.");
                ranges.Add(new(logical,bytes,physical));logical+=bytes;
            }
            Must(logical==last && offset<limit && a.Data[offset]==0,"Incomplete NTFS mapping.");
        }
        public byte[] Get(long pos,int length)
        {
            Must(length is >=0 and <=8388608 && pos>=0 && pos<=Length-length,"NTFS read exceeds stream.");
            if(resident!=null)return resident.AsSpan((int)pos,length).ToArray();
            var bytes=new byte[length];
            int done=0;
            while(done<length)
            {
                var part=ranges.Find(r=>pos>=r.Logical && pos<r.Logical+r.Length);
                Must(part.Length>0,"Missing extent in NTFS stream.");
                int take=(int)Math.Min(length-done,part.Logical+part.Length-pos);
                stream.Position=part.Physical+pos-part.Logical;
                stream.ReadExactly(bytes,done,take);
                pos+=take;done+=take;
            }
            return bytes;
        }
    }
    static int Unit(byte encoded,int cluster)
    {
        int number=unchecked((sbyte)encoded);
        Must(number!=0 && number>=-16,"Bad NTFS record encoding.");
        int result=number<0?1<<-number:number*cluster;
        Must(result is >=512 and <=65536 && result%512==0,"Bad NTFS record size.");
        return result;
    }
    public NtfsIndex(Stream disk)
    {
        volume=disk;
        var boot=ReadAt(volume,0,512);
        Must(U16(boot,11)==512 && boot[13] is 1 or 2 or 4 or 8 or 16 or 32 or 64 or 128,"Unsupported NTFS sector structure.");
        cluster=boot[13]*512;
        recordSize=Unit(boot[64],cluster);indexSize=Unit(boot[68],cluster);
        var entry=ReadAt(volume,I64(boot,48)*cluster,recordSize);
        ProtectRecord(entry,"FILE"u8);
        var attrs=Attributes(entry);
        mft=OpenAttr(attrs,0x80,"");
        var lists=attrs.Where(a=>a.Type==0x20).ToArray();
        if(lists.Length==0)return;
        Must(lists.Length==1,"Unsupported NTFS attribute list.");
        var list=new Mapping(volume,cluster,lists[0]);
        var bytes=list.Get(0,(int)list.Length);
        for(int i=0;i+26<=bytes.Length;)
        {
            uint type=U32(bytes,i);
            if(type==0xffffffff)break;
            int n=U16(bytes,i+4);
            Must(n>=26 && i+n<=bytes.Length,"Invalid NTFS attribute list entry.");
            if(type==0x80 && bytes[i+6]==0 && I64(bytes,i+8)!=0){
                ulong reference=U64(bytes,i+16);
                int id=U16(bytes,i+24);
                var extension=Record(reference);
                Must((U64(extension,32)&RecordMask)==0 && U16(extension,38)==U16(entry,16),"Incorrect MFT extension.");
                mft.Add(Attributes(extension).Single(a=>a.Type==type && a.Name=="" && a.Id==id));
            }
            i+=n;
        }
    }
    static void ProtectRecord(byte[] b,ReadOnlySpan<byte> signature)
    {
        Must(b.AsSpan(0,4).SequenceEqual(signature),"Incorrect NTFS record signature.");
        int at=U16(b,4),count=U16(b,6);
        Must(count==b.Length/512+1 && at>=8 && at+2*count<=510,"Unexpected NTFS fixup array.");
        for(int j=1;j<count;j++){
            int offset=j*512-2;
            Must(U16(b,offset)==U16(b,at),"Torn NTFS record.");
            Put16(b,offset,U16(b,at+2*j));
        }
    }
    byte[] Record(ulong reference)
    {
        var b=mft.Get((long)(reference&RecordMask)*recordSize,recordSize);
        ProtectRecord(b,"FILE"u8);
        Must((U16(b,22)&1)!=0 && ((reference>>48)==0 || (ulong)U16(b,16)==(reference>>48)),"Deleted or stale NTFS reference.");
        return b;
    }
    static List<Attr> Attributes(byte[] record)
    {
        var found=new List<Attr>();
        int used=(int)U32(record,24),start=U16(record,20);
        Must(used<=record.Length && start>=42 && start<used,"Invalid NTFS record bounds.");
        while(start+4<=used)
        {
            uint type=U32(record,start);
            if(type==uint.MaxValue)return found;
            int length=(int)U32(record,start+4);
            Must(length>=24 && length%8==0 && start+length<=used,"Invalid NTFS attribute length.");
            int nameLength=record[start+9]*2,nameOffset=U16(record,start+10);
            Must(nameLength==0 || nameOffset+nameLength<=length,"Invalid NTFS attribute name length.");
            var name=nameLength==0?"":Encoding.Unicode.GetString(record,start+nameOffset,nameLength);
            found.Add(new Attr(type,name,U16(record,start+14),U16(record,start+12),record[start+8]==1,record,start,length));
            start+=length;
        }
        throw new ValidationError("Missing attribute terminator.");
    }
    Mapping OpenAttr(List<Attr> attrs,uint type,string name)
    {
        var values=attrs.Where(a=>a.Type==type&&a.Name==name).OrderBy(a=>a.Remote?I64(a.Data,a.Start+16):0L).ToArray();
        Must(values.Length>0,"Missing NTFS attribute.");
        var map=new Mapping(volume,cluster,values[0]);
        foreach(var rest in values.Skip(1))map.Add(rest);
        return map;
    }
    IEnumerable<Entry> Contents(ulong dir)
    {
        var record=Record(dir);
        var attrs=Attributes(record);
        Must((U16(record,22)&2)!=0 && !attrs.Any(a=>a.Type==0xc0),"Not an ordinary NTFS directory.");
        var root=attrs.Single(a=>a.Type==0x90 && a.Name=="$I30").Resident();
        Must(U32(root,0)==0x30 && U32(root,8)==indexSize,"Unsupported NTFS directory index.");
        Mapping? more=null;
        var seen=new HashSet<long>();
        return Enumerate(root,16,0);
        IEnumerable<Entry> Enumerate(byte[] block,int basis,int depth)
        {
            int pos=basis+(int)U32(block,basis),end=basis+(int)U32(block,basis+4);
            Must(depth<=10 && pos>=basis+16 && end<=block.Length && pos<end,"Invalid NTFS index node.");
            while(pos+16<=end)
            {
                int size=U16(block,pos+8),key=U16(block,pos+10),flags=U16(block,pos+12);
                Must(size>=16 && size%8==0 && pos+size<=end && key<=size-16 && flags<=3,"Invalid NTFS index entry.");
                if((flags&1)!=0){
                    more??=OpenAttr(attrs,0xa0,"$I30");
                    long vcn=I64(block,pos+size-8);
                    Must(vcn>=0 && seen.Add(vcn) && seen.Count<=256,"Invalid or excessive directory index links.");
                    var page=more.Get(vcn*(cluster<=indexSize?cluster:512),indexSize);
                    ProtectRecord(page,"INDX"u8);
                    Must(I64(page,16)==vcn,"NTFS index pointer mismatch.");
                    foreach(var item in Enumerate(page,24,depth+1))yield return item;
                }
                if((flags&2)!=0)yield break;
                int n=pos+16;
                Must(key>=66 && key>=66+block[n+64]*2 && (U64(block,n)&RecordMask)==(dir&RecordMask),"Invalid directory key.");
                if(block[n+65]!=2){
                    var name=Encoding.Unicode.GetString(block,n+66,block[n+64]*2);
                    yield return new Entry(U64(block,pos),name);
                }
                pos+=size;
            }
            throw new ValidationError("Missing NTFS index terminator.");
        }
    }
    public IEnumerable<Report> Reports()
    {
        var located=Contents(5).Where(e=>e.Name.Equals("FahaTest",StringComparison.OrdinalIgnoreCase)).ToArray();
        Must(located.Length==1,"No unique FahaTest directory.");
        ulong folder=located[0].Reference;
        foreach(var entry in Contents(folder).Where(e=>Report.ValidName(e.Name)))
        {
            var record=Record(entry.Reference);
            Must((U16(record,22)&2)==0 && U64(record,32)==0,"Report is not an ordinary file.");
            var attrs=Attributes(record);
            Must(!attrs.Any(a=>a.Type is 0xc0 or 0x20 || (a.Type==0x80&&(a.Name!=""||a.Flags!=0))),"Unsupported report link or data type.");
            var names=attrs.Where(a=>a.Type==0x30).Select(a=>a.Resident()).ToArray();
            var regular=names.Where(n=>n[65]!=2).ToArray();
            Must(regular.Length==1&&names.All(n=>(U64(n,0)&RecordMask)==(folder&RecordMask))&&
                Encoding.Unicode.GetString(regular[0],66,regular[0][64]*2)==entry.Name,"Ambiguous report link.");
            var stream=OpenAttr(attrs,0x80,"");
            Must(stream.Length is >0 and <=Report.MaxSize,"Invalid report length.");
            yield return new Report(entry.Name,stream.Get(0,(int)stream.Length));
        }
    }
}

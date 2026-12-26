using DiscUtils;
using DiscUtils.Ntfs;
using DiscUtils.Streams;
using System.Diagnostics;
using System.Text;
using static ReaderChecks;

internal static class Fixture
{
    const long MiB=1L<<20,Capacity=144*MiB,Start=6*MiB,Size=128*MiB;
    const string UserName="User-20261219-000300-456.json",AdminName="Admin-20261219-010200-001.txt";
    static byte[] Utf8(string text)=>[..Encoding.UTF8.Preamble,..Encoding.UTF8.GetBytes(text)];
    static byte[] User=>Utf8("{\"Schema\":\"FahaOS.guest-check.1\",\"Role\":\"User\",\"Errors\":[],\"ProblemCount\":0,\"Preview\":{\"Test\":\""+new string('x',149000)+"\"}}");
    static byte[] Admin=>Utf8("BEGIN Admin / isolated Windows guest\r\nEND Admin / 0 query or interaction issue(s) / C:\\FahaTest\r\n");
    static void Build(string raw)
    {
        using var f=new FileStream(raw,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None);
        f.SetLength(Capacity);
        byte[] mbr=new byte[512];mbr[450]=0xee;
        long last=Capacity/512-1;
        Put32(mbr,454,1);Put32(mbr,458,(uint)last);Put16(mbr,510,0xaa55);
        f.Write(mbr);
        byte[] table=new byte[16384];
        void Add(int index,Guid type,long start,long length)
        {
            int o=index*128;
            type.TryWriteBytes(table.AsSpan(o,16));
            Guid.NewGuid().TryWriteBytes(table.AsSpan(o+16,16));
            Put64(table,o+32,start/512);Put64(table,o+40,(start+length)/512-1);
        }
        Add(0,Gpt.Msr,MiB,MiB);
        Add(1,Gpt.Efi,2*MiB,4*MiB);
        Add(2,Gpt.Basic,Start,Size);
        Add(3,Gpt.Recovery,Start+Size,8*MiB);
        Guid id=Guid.NewGuid();
        void Header(long lba,long other,long array)
        {
            byte[] h=new byte[512];
            "EFI PART"u8.CopyTo(h);
            Put32(h,8,0x10000);Put32(h,12,92);
            Put64(h,24,lba);Put64(h,32,other);Put64(h,40,34);Put64(h,48,last-33);
            id.TryWriteBytes(h.AsSpan(56,16));Put64(h,72,array);Put32(h,80,128);Put32(h,84,128);
            Put32(h,88,Gpt.Crc(table));Put32(h,16,Gpt.Crc(h.AsSpan(0,92)));
            f.Position=lba*512;f.Write(h);f.Position=array*512;f.Write(table);
        }
        Header(1,last,2);Header(last,1,last-32);
        f.Position=(1L<<20)+65530;
        f.Write("SplitAcrossCluster"u8);
        using var part=new SubStream(f,Start,Size);
        byte[] boot=new byte[8192];boot[0]=0xeb;boot[1]=0x52;boot[2]=0x90;Put16(boot,510,0xaa55);
        using var fs=NtfsFileSystem.Format(part,"SYNTHETIC",Geometry.FromCapacity(Capacity),Start/512,Size/512,boot);
        void Write(string path,byte[] payload)
        {
            using var file=fs.OpenFile(path,FileMode.CreateNew,FileAccess.Write);
            file.Write(payload);
        }
        fs.CreateDirectory(@"FahaTest");
        fs.CreateDirectory(@"FahaTest\Another");
        fs.CreateDirectory(@"Outside");
        Write(@"Outside\"+UserName,Utf8("Must ignore this path."));
        Write(@"FahaTest\Another\"+AdminName,Utf8("Must ignore subdirectories."));
        for(int i=0;i<65;i++){
            Write($@"root-unused-{i:0000}.tmp",[1,2,3]);
            Write($@"FahaTest\not-a-report-{i:0000}.txt",[4,5,6]);
        }
        Write(@"FahaTest\"+UserName,User);
        Write(@"FahaTest\"+AdminName,Admin);
    }
    static void ConvertSample(string dir,string raw,string image)
    {
        const string imageTool=@"D:\Win11\tmp\QemuLab\portable\qemu-img.exe";
        Must(File.Exists(imageTool),"Test fixture requires the previously verified qemu-img.exe.");
        var psi=new ProcessStartInfo(imageTool){UseShellExecute=false,WorkingDirectory=dir,CreateNoWindow=true};
        foreach(var arg in new[]{"convert","-f","raw","-O","qcow2",raw,image})psi.ArgumentList.Add(arg);
        using var p=Process.Start(psi)??throw new IOException("qemu-img did not start");
        Must(p.WaitForExit(60000)&&p.ExitCode==0,"Sample QCOW2 conversion failed.");
    }
    static void Reject(Action action)
    {
        try {action();}
        catch(ValidationError){return;}
        throw new ValidationError("A deliberately invalid fixture passed unexpectedly.");
    }
    public static void Run()
    {
        string parent=Path.GetFullPath(Path.Combine(AppContext.BaseDirectory,@"..\..\.."));
        Must(parent.Equals(@"D:\Win11\Tests\GuestRead",StringComparison.OrdinalIgnoreCase),"Must run a local project build.");
        string dir=Path.Combine(parent,"fixture-"+Guid.NewGuid().ToString("N"));
        GuestRead.CheckPath(dir);Directory.CreateDirectory(dir);
        var raw=Path.Combine(dir,"synthetic.raw");
        var image=Path.Combine(dir,"synthetic.qcow2");
        try{
            Build(raw);
            ConvertSample(dir,raw,image);
            using var input=File.Open(image,FileMode.Open,FileAccess.Read,FileShare.None);
            bool locked=false;
            try{ using var another=File.OpenRead(image); }catch(IOException){locked=true;}
            Must(locked,"Exclusive source lock not enforced.");
            using(var q=new Qcow2(input,true)){
                Must(!q.CanWrite && q.Length==Capacity,"Incorrect disk mode.");
                Must(ReadAt(q,MiB+65530,18).AsSpan().SequenceEqual("SplitAcrossCluster"u8),"Cross-cluster read mismatch.");
                Must(ReadAt(q,MiB*138,65536).All(b=>b==0),"Unallocated region did not read as zero.");
                var map=Gpt.Windows(q,true);
                Must(map==(Start,Size),"Wrong Windows partition.");
            }
            Console.WriteLine("PASS qcow2 v3 / 64K / read-only lock / zero sectors / cross-cluster / primary and backup GPT.");
            Reject(()=>new Qcow2(input));
            byte[] header=ReadAt(input,0,512);
            foreach(int index in new[]{0,7,23,15,19,35,63,71,79,87,95}){
                byte[] bad=header.ToArray();bad[index]^=0x20;
                Reject(()=>new Qcow2(new MemoryStream(bad,false),true));
            }
            Reject(()=>GuestRead.SafeName("..\\bad"));
            Reject(()=>GuestRead.SafeName("NUL"));
            Reject(()=>GuestRead.SafeName("Test:info"));
            foreach(var pair in new[]{(UserName,User),(AdminName,Admin)}){
                new Report(pair.Item1,pair.Item2).Validate();
                new Report(pair.Item1,pair.Item2[3..]).Validate();
                Reject(()=>new Report(pair.Item1,[..pair.Item2,0xff]).Validate());
                Reject(()=>new Report(pair.Item1,[..pair.Item2[3..],0xc0,0x80]).Validate());
            }
            Reject(()=>new Report(AdminName,Encoding.UTF8.GetBytes("BEGIN Admin / isolated Windows guest\r\nC:\\Users\\BAD\r\nEND Admin / 0 issues / C:\\FahaTest")).Validate());
            Console.WriteLine("PASS strict UTF-8 JSON/TXT, BOM optional, malformed and overlong sequences and private path refused.");
            const string demo="""{"Schema":"FahaOS.guest-check.1","Role":"Admin","Errors":[],"ProblemCount":0,"SetupSignals":{"Panther\\unattend.xml":{"EncryptionFlagLines":1,"EncryptionComponentLines":1,"SpecializeLines":2,"LocalAccountsLines":0}}}""";
            var filename=Path.ChangeExtension(AdminName,"json");
            new Report(filename,Encoding.UTF8.GetBytes(demo)).Validate();
            Reject(()=>new Report(filename,Utf8(demo.Replace("unattend.xml","untrusted.xml"))).Validate());
            Reject(()=>new Report(filename,Utf8(demo.Replace("Lines\":1","Lines\":\"raw\""))).Validate());
            Reject(()=>new Report(filename,Utf8(demo.Replace("SetupSignals","UnknownFields"))).Validate());
            Console.WriteLine("PASS approved setup aggregate counts only, unknown paths, raw payloads and extra fields rejected.");
            Reject(()=>new Report("User-20261219-000300-456.txt",Utf8("other")).Validate());
            Reject(()=>new Report(AdminName,Utf8("BEGIN Admin / isolated Windows guest\r\nC:\\Users\\BAD\r\nEND Admin / 0 issues / C:\\FahaTest")).Validate());
            Reject(()=>new Report("bad.json",User).Validate());
            Console.WriteLine("PASS invalid format, malformed names, unexpected and identifying text refused.");
            foreach(bool direct in new[]{true,false}){
                var records=GuestRead.Collect(input,direct,true);
                Must(records.Count==2 && records.Single(r=>r.Name==UserName).Data.SequenceEqual(User) &&
                    records.Single(r=>r.Name==AdminName).Data.SequenceEqual(Admin),"Unexpected synthetic report extraction.");
                var dest=Path.Combine(dir,direct?"direct":"discutils");
                GuestRead.Save(dest,records);
                GuestRead.Save(dest,records);
                Must(Directory.GetFiles(dest).Length==2,"Non-whitelisted file was written.");
                File.WriteAllText(Path.Combine(dest,AdminName),"test collision");
                Reject(()=>GuestRead.Save(dest,records));
                Console.WriteLine("PASS "+(direct?"independent NTFS index":"DiscUtils")+" / 2 reports / reserved paths ignored / differing output preserved.");
            }
            Console.WriteLine("All checks complete. Only synthetic test data was used.");
        }finally{
            if(Path.GetDirectoryName(dir)==parent && Path.GetFileName(dir).StartsWith("fixture-",StringComparison.Ordinal)){
                GuestRead.CheckPath(dir);
                foreach(var path in new[]{raw,image})if(File.Exists(path))File.Delete(path);
                foreach(var subdir in new[]{"direct","discutils"}){
                    string sub=Path.Combine(dir,subdir);
                    if(!Directory.Exists(sub))continue;
                    foreach(var name in new[]{UserName,AdminName}){
                        string file=Path.Combine(sub,name);
                        if(File.Exists(file))File.Delete(file);
                    }
                    if(!Directory.EnumerateFileSystemEntries(sub).Any())Directory.Delete(sub);
                }
                if(!Directory.EnumerateFileSystemEntries(dir).Any())Directory.Delete(dir);
            }
        }
    }
}

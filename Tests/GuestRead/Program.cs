using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using DiscUtils.Ntfs;
using DiscUtils.Streams;
using static ReaderChecks;
[assembly:System.Runtime.Versioning.SupportedOSPlatform("windows")]

internal record Report(string Name,byte[] Data)
{
    public const int MaxSize=1024*1024;
    const string Pattern=@"\A(User|Admin)-[0-9]{8}-[0-9]{6}-[0-9]{3}\.(json|txt)\z";
    public static bool ValidName(string name)=>Regex.IsMatch(name,Pattern,RegexOptions.CultureInvariant);
    public void Validate()
    {
        Must(ValidName(Name)&&Data.Length is >0 and <=MaxSize,"Unexpected report naming or size.");
        // UTF8Encoding.GetBytes does not insert a preamble, even with encoderShouldEmitUTF8Identifier.
        var payload=Data.AsSpan();
        if(payload.StartsWith(Encoding.UTF8.Preamble))payload=payload[Encoding.UTF8.Preamble.Length..];
        string text;
        try { text=new UTF8Encoding(false,true).GetString(payload); }
        catch(DecoderFallbackException){ throw new ValidationError("Invalid UTF-8 report bytes."); }
        Must(!text.Contains('\0') && !Regex.IsMatch(text,@"(?i)(?:S-1-5-\d+-|\\Users\\|(?:\d{6}-){7}\d{6}|[\w.+-]+@[\w.-]+\.\w+|access[_-]?token|recovery[_-]?(?:password|key)|private[_-]?key|password\s*[:=])",RegexOptions.CultureInvariant|RegexOptions.NonBacktracking,TimeSpan.FromSeconds(2)),"Unexpected identifying or sensitive material in report.");
        var role=Name.Split('-')[0];
        if(Name.EndsWith(".json",StringComparison.Ordinal)){
            using var doc=JsonDocument.Parse(text,new JsonDocumentOptions{MaxDepth=16,AllowDuplicateProperties=false});
            var root=doc.RootElement;
            Must(root.ValueKind==JsonValueKind.Object &&
                root.GetProperty("Schema").GetString()=="FahaOS.guest-check.1" &&
                root.GetProperty("Role").GetString()==role &&
                root.GetProperty("Errors").ValueKind==JsonValueKind.Array &&
                root.GetProperty("ProblemCount").GetInt32()==root.GetProperty("Errors").GetArrayLength(),"Unknown or incomplete guest report.");
            string[] known=["Schema","Role","AtUTC","EndUTC","Isolation","Errors","ProblemCount","Windows","Network","Accounts",
                "EncryptionPolicy","Encryption","EncryptionEventCounts","SetupSignals","TPM","SecureBoot","SecureBootRegistry","UefiBootType","DriverWarningCount",
                "Services","Features","PrintQueues","WinRE","CoreFiles","DeliveryOptimization","PowerPrivacy","Provisioned","AllUsers","AppLocation",
                "EdgeAndOneDrive","CurrentUser","DesktopBefore","ClipboardSwitches","DesktopFiles","StartLink","StartIndex","Installed",
                "InstallationMedia","Control","Preview","DesktopAfter","ObservedSettingsDrift"];
            Must(root.EnumerateObject().All(p=>known.Contains(p.Name)),"Unexpected report fields.");
            if(root.TryGetProperty("SetupSignals",out var signals)&&signals.ValueKind!=JsonValueKind.Null){
                Must(role=="Admin"&&signals.ValueKind==JsonValueKind.Object,"Unknown setup status section.");
                foreach(var record in signals.EnumerateObject()){
                    Must(record.Name is @"Panther\setupact.log" or @"Panther\UnattendGC\setupact.log" or @"Panther\unattend.xml","Unknown setup source.");
                    Must(record.Value.ValueKind==JsonValueKind.Object && record.Value.EnumerateObject().Count()==4,"Incomplete setup counters.");
                    foreach(var prop in record.Value.EnumerateObject()){
                        Must(prop.Name is "EncryptionFlagLines" or "EncryptionComponentLines" or "SpecializeLines" or "LocalAccountsLines","Unknown setup metric.");
                        Must(prop.Value.ValueKind==JsonValueKind.Number&&prop.Value.TryGetInt32(out int value)&&value>=0,"Expected setup line counts only.");
                    }
                }
            }
        }else{
            Must(text.StartsWith("BEGIN "+role+" / isolated Windows guest",StringComparison.Ordinal) &&
                 text.TrimEnd().EndsWith(@" / C:\FahaTest",StringComparison.Ordinal) &&
                 text.Contains("END "+role+" / ") && text.Length<16384,"Unrecognized summary.");
        }
    }
}
internal static class GuestRead
{
    const string Work=@"D:\Win11\tmp\InstallCheck";
    public static int Main(string[] args)
    {
        try{
            if(args is ["selftest"]){Fixture.Run();return 0;}
            if(args.Length is <2 or >3 || args[0]!="extract" || (args.Length==3 && args[2]!="--direct")){
                Console.Error.WriteLine("GuestRead selftest | extract <name> [--direct]");return 2;
            }
            string name=SafeName(args[1]);
            string source=Path.Combine(Work,name,"system.qcow2");
            string target=Path.Combine(Work,"extracted",name);
            Must(File.Exists(source),"Guest system.qcow2 not found.");
            CheckPath(source);
            CheckPath(target);
            // Keeping FileShare.None for the full read forbids a concurrent QCOW2 writer.
            using var input=new FileStream(source,FileMode.Open,FileAccess.Read,FileShare.None,65536,FileOptions.RandomAccess);
            var files=Collect(input,args.Length==3,false);
            Save(target,files);
            Console.WriteLine($"Reports {files.Count}  {target}");
            return 0;
        }catch(ValidationError e){Console.Error.WriteLine("STOP: "+e.Message);return 1;}
        catch(Exception e){
            // Never print arbitrary guest data, other filenames, or account IDs in an exception.
            Console.Error.WriteLine($"STOP: {e.GetType().Name} 0x{e.HResult:X8}. Confirm shutdown and layout. An unsupported NTFS layout can be retried using --direct.");
            return 1;
        }
    }
    internal static string SafeName(string name)
    {
        Must(Regex.IsMatch(name,@"\A[A-Za-z0-9][A-Za-z0-9_.-]{0,95}\z") &&
            !name.EndsWith('.')&&!name.Contains("..")&&!Regex.IsMatch(name,@"(?i)^(?:CON|NUL|AUX|PRN|COM[0-9]|LPT[0-9]|extracted)(?:\.|$)"),"Invalid guest directory name.");
        return name;
    }
    internal static void CheckPath(string path)
    {
        for(string? cur=Path.GetFullPath(path);cur!=null;cur=Path.GetDirectoryName(cur)){
            try{Must((File.GetAttributes(cur)&(FileAttributes.ReparsePoint|FileAttributes.Device))==0,"Reparse/device path rejected.");}
            catch(FileNotFoundException){}catch(DirectoryNotFoundException){}
        }
    }
    static IEnumerable<Report> FromLibrary(Stream partition)
    {
        using var fs=new NtfsFileSystem(partition);
        const string folder=@"\FahaTest";
        Must(fs.DirectoryExists(folder)&&!fs.GetAttributes(folder).HasFlag(FileAttributes.ReparsePoint),"Missing FahaTest directory or reparse point.");
        foreach(string path in fs.GetFiles(folder,"*.*",SearchOption.TopDirectoryOnly)){
            string name=Path.GetFileName(path);
            if(!Report.ValidName(name))continue;
            Must(path.TrimStart('\\').Equals(@"FahaTest\"+name,StringComparison.OrdinalIgnoreCase),"Outside allowed folder.");
            Must((fs.GetAttributes(path)&(FileAttributes.ReparsePoint|FileAttributes.Directory|FileAttributes.Encrypted|FileAttributes.Compressed|FileAttributes.SparseFile))==0 &&
                !fs.HasHardLinks(path)&&fs.GetAlternateDataStreams(path).Length==0,"Unexpected attribute or link. If DOS aliases are present use --direct.");
            Must(fs.GetFileLength(path) is >0 and <=Report.MaxSize,"Invalid report length.");
            using var file=fs.OpenFile(path,FileMode.Open,FileAccess.Read);
            yield return new Report(name,ReadAt(file,0,(int)file.Length));
        }
    }
    internal static List<Report> Collect(Stream input,bool direct,bool sample)
    {
        using var disk=new Qcow2(input,sample);
        var p=Gpt.Windows(disk,sample);
        Console.WriteLine($"GPT Windows partition offset {p.Start} length {p.Size} / FahaPE 96237 MiB layout match: {p.Size==(96237L<<20)}");
        using var partition=new SubStream(disk,p.Start,p.Size);
        var boot=ReadAt(partition,0,512);
        Must(!boot.AsSpan(3,8).SequenceEqual("-FVE-FS-"u8),"The guest volume reports BitLocker. No decryption is performed.");
        Must(boot.AsSpan(3,8).SequenceEqual("NTFS    "u8) && U16(boot,510)==0xaa55,"Expected an unencrypted NTFS volume.");
        List<Report> Get(bool useDirect)
        {
            partition.Position=0;
            var items=useDirect?new NtfsIndex(partition).Reports():FromLibrary(partition);
            var files=new List<Report>();
            var names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach(var report in items){
                Must(files.Count<128 && names.Add(report.Name) && files.Sum(f=>f.Data.Length)+report.Data.Length<=16<<20,"Too many reports or duplicate name.");
                report.Validate();files.Add(report);
            }
            Must(files.Count>0,"No recognized guest reports.");
            return files.OrderBy(f=>f.Name,StringComparer.Ordinal).ToList();
        }
        return Get(direct);
    }
    internal static void Save(string dest,IReadOnlyCollection<Report> reports)
    {
        CheckPath(dest);
        foreach(var r in reports){
            r.Validate();
            var path=Path.Combine(dest,r.Name);
            CheckPath(path);
            Must(!Directory.Exists(path)&&(!File.Exists(path)||(new FileInfo(path).Length==r.Data.Length&&File.ReadAllBytes(path).SequenceEqual(r.Data))),"Existing report differs; nothing overwritten.");
        }
        Directory.CreateDirectory(dest);CheckPath(dest);
        foreach(var r in reports){
            var path=Path.Combine(dest,r.Name);
            if(!File.Exists(path)){
                using var f=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None);
                f.Write(r.Data);f.Flush(true);
            }
            Must(File.ReadAllBytes(path).SequenceEqual(r.Data),"Report readback failed.");
            Console.WriteLine($"{Convert.ToHexString(SHA256.HashData(r.Data))}  {r.Name}");
        }
    }
}

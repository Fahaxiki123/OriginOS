using System;
using System.Text;
using System.IO;
using System.Diagnostics;
using System.Security.Cryptography;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace FahaMedia {
    public static class Imaging {
        [DllImport("wimgapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern IntPtr WIMCreateFile(string path, uint access, uint disposition, uint flags, uint compression, out uint creation);
        [DllImport("wimgapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern bool WIMSetTemporaryPath(IntPtr wim, string path);
        [DllImport("wimgapi.dll", ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern IntPtr WIMLoadImage(IntPtr wim, uint index);
        [DllImport("wimgapi.dll", ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern bool WIMExportImage(IntPtr image, IntPtr targetWim, uint flags);
        [DllImport("wimgapi.dll", ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern bool WIMSetBootImage(IntPtr wim, uint index);
        [DllImport("wimgapi.dll", ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern bool WIMGetImageInformation(IntPtr image, out IntPtr text, out uint size);
        [DllImport("wimgapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern bool WIMSplitFile(IntPtr image, string path, ref ulong size, uint flags);
        [DllImport("wimgapi.dll", ExactSpelling=true, SetLastError=true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        static extern bool WIMCloseHandle(IntPtr image);
        [DllImport("kernel32.dll")]
        static extern IntPtr LocalFree(IntPtr memory);
        static IntPtr ReadHandle(string file) {
            uint unused;
            IntPtr h=WIMCreateFile(file,0x80000000,3,0,0,out unused);
            if(h==IntPtr.Zero || h==new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
            return h;
        }
        public static string ImageXml(string file) {
            IntPtr h=ReadHandle(file),p=IntPtr.Zero;
            try {
                uint size;
                if(!WIMGetImageInformation(h,out p,out size)) throw new Win32Exception(Marshal.GetLastWin32Error());
                if(size>16777216 || size<2 || size%2!=0) throw new InvalidDataException("WIM XML size");
                return Marshal.PtrToStringUni(p,(int)size/2).Trim('\0','\uFEFF');
            } finally {
                if(p!=IntPtr.Zero)LocalFree(p);
                WIMCloseHandle(h);
            }
        }
        public static void Split(string file,string output,ulong size) {
            if (File.Exists(output)) throw new IOException("Split output already exists");
            IntPtr h=ReadHandle(file);
            try {
                if(!WIMSplitFile(h,output,ref size,0)) throw new Win32Exception(Marshal.GetLastWin32Error());
            } finally {WIMCloseHandle(h);}
        }
        public static void ExportIndex(string sourceWim,int index,string outputWim,string scratchDir) {
            if (File.Exists(outputWim)) throw new IOException("Export output already exists");
            if (index<1) throw new ArgumentOutOfRangeException("index");
            Directory.CreateDirectory(scratchDir);
            IntPtr src=ReadHandle(sourceWim), dst=IntPtr.Zero, img=IntPtr.Zero;
            try {
                if(!WIMSetTemporaryPath(src,scratchDir)) throw new Win32Exception(Marshal.GetLastWin32Error());
                uint created;
                // GENERIC_READ | GENERIC_WRITE (0xC0000000), WIM_CREATE_NEW (1), WIM_COMPRESS_LZX (2)
                dst=WIMCreateFile(outputWim,0xC0000000u,1,0,2,out created);
                if(dst==IntPtr.Zero || dst==new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
                if(!WIMSetTemporaryPath(dst,scratchDir)) throw new Win32Exception(Marshal.GetLastWin32Error());
                img=WIMLoadImage(src,(uint)index);
                if(img==IntPtr.Zero || img==new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
                if(!WIMExportImage(img,dst,0)) throw new Win32Exception(Marshal.GetLastWin32Error());
            } finally {
                if(img!=IntPtr.Zero && img!=new IntPtr(-1)) WIMCloseHandle(img);
                if(dst!=IntPtr.Zero && dst!=new IntPtr(-1)) WIMCloseHandle(dst);
                WIMCloseHandle(src);
            }
        }
        // Portable .lnk containing only the environment-variable block: no creator SID, drive ID or machine name.
        public static void StartShortcut(string file) {
            const string target=@"%ProgramFiles%\FahaOS\FahaOS.exe";
            using(var w=new BinaryWriter(new FileStream(file,FileMode.CreateNew,FileAccess.Write))) {
                w.Write(76);
                w.Write(new Guid("00021401-0000-0000-C000-000000000046").ToByteArray());
                w.Write(0x02000380); // PreferEnvironmentPath, HasExpString, ForceNoLinkInfo, IsUnicode
                w.Write(new byte[36]); w.Write(1); w.Write(new byte[12]);
                w.Write(0x314);w.Write(0xA0000001u);
                var a=Encoding.ASCII.GetBytes(target);var u=Encoding.Unicode.GetBytes(target);
                w.Write(a);w.Write(new byte[260-a.Length]);w.Write(u);w.Write(new byte[520-u.Length]);w.Write(0);
            }
        }
        public static string ArchiveHash(string sevenZip,string iso,string member) {
            if (member.Contains("\"") || member.Contains("*") || iso.Contains("\"")) throw new ArgumentException("Invalid archive path");
            var start=new ProcessStartInfo(sevenZip,"x -tUdf -so -bsp0 -bse2 -- \""+iso+"\" \""+member+"\"");
            start.CreateNoWindow=true;start.UseShellExecute=false;start.RedirectStandardOutput=true;start.RedirectStandardError=true;
            using(var child=Process.Start(start))
            using(var sha=SHA256.Create()) {
                var errors=child.StandardError.ReadToEndAsync();
                byte[] hash=sha.ComputeHash(child.StandardOutput.BaseStream);
                child.WaitForExit();
                if(child.ExitCode!=0) throw new IOException("7-Zip "+member+" "+errors.Result);
                return BitConverter.ToString(hash).Replace("-","");
            }
        }
        // Read both El Torito boot records and compare the actual payloads with the original files.
        static void MatchBoot(BinaryReader r,byte[] catalog,int offset,string source) {
            if(catalog[offset]!=0x88 || catalog[offset+1]!=0) throw new InvalidDataException("missing no-emulation boot entry");
            long sector=BitConverter.ToUInt32(catalog,offset+8);
            if(sector<18 || sector*2048>=r.BaseStream.Length) throw new InvalidDataException("invalid boot image sector");
            r.BaseStream.Position=sector*2048;
            byte[] payload=File.ReadAllBytes(source), actual=r.ReadBytes(payload.Length);
            if(payload.Length==0 || actual.Length!=payload.Length) throw new InvalidDataException("short boot image");
            for(int n=0;n<payload.Length;n++) if(payload[n]!=actual[n]) throw new InvalidDataException("boot image mismatch");
        }
        public static void CheckBoot(string iso,string bios,string efi) {
            using(var r=new BinaryReader(File.OpenRead(iso))) {
                r.BaseStream.Position=17*2048;
                var descriptor=r.ReadBytes(2048);
                if(descriptor[0]!=0 || Encoding.ASCII.GetString(descriptor,1,5)!="CD001" ||
                   Encoding.ASCII.GetString(descriptor,7,23)!="EL TORITO SPECIFICATION")
                    throw new InvalidDataException("no El Torito descriptor");
                r.BaseStream.Position=BitConverter.ToUInt32(descriptor,71)*2048L;
                var catalog=r.ReadBytes(2048);int sum=0;
                for(int n=0;n<32;n+=2)sum+=BitConverter.ToUInt16(catalog,n);
                if((sum&65535)!=0 || catalog[0]!=1 || catalog[1]!=0 || catalog[30]!=85 || catalog[31]!=170 ||
                  (catalog[64]!=0x91 && catalog[64]!=0x90) || catalog[65]!=0xEF)
                    throw new InvalidDataException("boot catalog mismatch");
                MatchBoot(r,catalog,32,bios);MatchBoot(r,catalog,96,efi);
            }
        }
    }
}

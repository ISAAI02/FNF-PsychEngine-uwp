$ErrorActionPreference = "Stop"

function Get-HaxelibPath([string]$libName) {
    $raw = (& haxelib path $libName) 2>&1
    foreach ($line in $raw) {
        $trimmed = "$line".Trim()
        if ($trimmed -and -not $trimmed.StartsWith("-") -and (Test-Path $trimmed)) {
            $cur = $trimmed
            while ($cur -and -not (Test-Path (Join-Path $cur "haxelib.json"))) {
                $parent = Split-Path $cur -Parent
                if ($parent -eq $cur) { break }
                $cur = $parent
            }
            if (Test-Path (Join-Path $cur "haxelib.json")) {
                return $cur
            }
            return $trimmed
        }
    }
    throw "Could not locate haxelib path for '$libName'"
}

$hxcppRoot = Get-HaxelibPath "hxcpp"
$sysCpp = Join-Path $hxcppRoot "src\hx\libs\std\Sys.cpp"
$fileCpp = Join-Path $hxcppRoot "src\hx\libs\std\File.cpp"

if (-not (Test-Path $sysCpp)) {
    throw "Sys.cpp not found at $sysCpp"
}
if (-not (Test-Path $fileCpp)) {
    throw "File.cpp not found at $fileCpp"
}

# ============================================================================
# 1. Patch HXCPP Sys.cpp:
#    - Fix upstream HX_WINRT heap buffer overrun in _hx_std_sys_read_dir
#    - Enable UWP <fileapifromapp.h> Direct-USB fallback in:
#      _hx_std_sys_read_dir (FindFirstFileExFromAppW)
#      _hx_std_sys_exists   (GetFileAttributesExFromAppW)
#      _hx_std_sys_stat     (GetFileAttributesExFromAppW)
#      _hx_std_sys_file_type(GetFileAttributesExFromAppW)
# ============================================================================
$sysText = [System.IO.File]::ReadAllText($sysCpp)
if (($sysText.Contains("PSYCH_UWP_FROMAPP_SYS_HELPER") -or $sysText.Contains("PSYCH_UWP_FROMAPP_SYS_V2") -or $sysText.Contains("PSYCH_UWP_FROMAPP_SYS_V3")) -and -not $sysText.Contains("PSYCH_UWP_FROMAPP_SYS_V4")) {
    if (Test-Path (Join-Path $hxcppRoot ".git")) {
        & git -C $hxcppRoot checkout -- "src/hx/libs/std/Sys.cpp"
        Write-Host "[Reset] Restored clean Sys.cpp from git before applying V4 patch"
        $sysText = [System.IO.File]::ReadAllText($sysCpp)
    } else {
        $sysText = $sysText.Replace("#include <fileapifromapp.h>", "#include <windows.h>`r`n#include <fileapifromapp.h>")
    }
}
$sysModified = $false

if (-not $sysText.Contains("PSYCH_UWP_FROMAPP_SYS_V4")) {
    $sysHelper = @'
#include <string>
#ifdef HX_WINRT
#include <windows.h>
#include <fileapifromapp.h>
#include <stdint.h>
static std::wstring hx_winrt_norm_path(const wchar_t *wpath)
{
   if (!wpath) return std::wstring();
   std::wstring s(wpath);
   for (size_t i = 0; i < s.size(); ++i)
   {
      if (s[i] == L'/') s[i] = L'\\';
   }
   while (s.size() > 3 && s.back() == L'\\')
      s.pop_back();
   return s;
}
static std::wstring hx_winrt_utf8_to_norm(const char *u8)
{
   if (!u8 || !*u8) return std::wstring();
   int n = MultiByteToWideChar(CP_UTF8, 0, u8, -1, nullptr, 0);
   if (n <= 1) return std::wstring();
   std::wstring s((size_t)(n - 1), L'\0');
   MultiByteToWideChar(CP_UTF8, 0, u8, -1, &s[0], n);
   return hx_winrt_norm_path(s.c_str());
}
static time_t hx_winrt_filetime_to_timet(const FILETIME &ft)
{
   uint64_t ticks = ((uint64_t)ft.dwHighDateTime << 32) | (uint64_t)ft.dwLowDateTime;
   const uint64_t EPOCH_DIFF = 116444736000000000ULL;
   if (ticks <= EPOCH_DIFF) return (time_t)0;
   return (time_t)((ticks - EPOCH_DIFF) / 10000000ULL);
}
#endif
// PSYCH_UWP_FROMAPP_SYS_V4
'@
    $anchor = "#include <locale.h>"
    if ($sysText.Contains("PSYCH_UWP_FROMAPP_SYS_HELPER") -or $sysText.Contains("PSYCH_UWP_FROMAPP_SYS_V2") -or $sysText.Contains("PSYCH_UWP_FROMAPP_SYS_V3")) {
        $sysText = $sysText.Replace("// PSYCH_UWP_FROMAPP_SYS_HELPER", "// PSYCH_UWP_FROMAPP_SYS_V4")
        $sysText = $sysText.Replace("// PSYCH_UWP_FROMAPP_SYS_V2", "// PSYCH_UWP_FROMAPP_SYS_V4")
        $sysText = $sysText.Replace("// PSYCH_UWP_FROMAPP_SYS_V3", "// PSYCH_UWP_FROMAPP_SYS_V4")
        $sysModified = $true
    } elseif ($sysText.Contains($anchor)) {
        $idx = $sysText.IndexOf($anchor)
        $sysText = $sysText.Substring(0, $idx + $anchor.Length) + "`r`n" + $sysHelper + $sysText.Substring($idx + $anchor.Length)
        $sysModified = $true
    } else {
        throw "Could not find #include <locale.h> in $sysCpp"
    }
}

if (-not $sysText.Contains("PSYCH_UWP_FROMAPP_READ_DIR")) {
    $readDirPattern = '(?s)Array<String>\s+_hx_std_sys_read_dir\(\s*String\s+p\s*\)\s*\{.*?\n\}'
    $readDirReplacement = @'
Array<String> _hx_std_sys_read_dir( String p )
{
   // PSYCH_UWP_SAFE_READ_DIR / PSYCH_UWP_FROMAPP_READ_DIR:
   // Fix upstream HXCPP HX_WINRT heap buffer overrun and support Direct-USB FindFirstFileExFromAppW
   Array<String> result = Array_obj<String>::__new();

#if defined(NEKO_WINDOWS)
   hx::strbuf wbuf;
   const wchar_t *path = p.wchar_str(&wbuf);
   if (!path || !*path)
      hx::Throw(HX_CSTRING("Invalid directory"));

   std::wstring searchPath(path);
   for (size_t i = 0; i < searchPath.size(); ++i)
   {
      if (searchPath[i] == L'/') searchPath[i] = L'\\';
   }
   while (searchPath.size() > 3 && searchPath.back() == L'\\')
      searchPath.pop_back();
   if (!searchPath.empty() && searchPath.back() != L'\\')
      searchPath.push_back(L'\\');
   searchPath += L"*";

   WIN32_FIND_DATAW d = {};
   hx::EnterGCFreeZone();
#ifdef HX_WINRT
   HANDLE handle = FindFirstFileExFromAppW(searchPath.c_str(), FindExInfoBasic, &d, FindExSearchNameMatch, NULL, FIND_FIRST_EX_LARGE_FETCH);
   if( handle == INVALID_HANDLE_VALUE )
   {
      handle = FindFirstFileExW(searchPath.c_str(), FindExInfoBasic, &d, FindExSearchNameMatch, NULL, 0);
   }
#else
   HANDLE handle = FindFirstFileExW(searchPath.c_str(), FindExInfoBasic, &d, FindExSearchNameMatch, NULL, 0);
#endif
   if( handle == INVALID_HANDLE_VALUE )
   {
      hx::ExitGCFreeZone();
      hx::Throw(HX_CSTRING("Invalid directory"));
   }
   while( true )
   {
      if( d.cFileName[0] != L'.' || (d.cFileName[1] != 0 && (d.cFileName[1] != L'.' || d.cFileName[2] != 0)) )
      {
         hx::ExitGCFreeZone();
         result->push(String::create(d.cFileName));
         hx::EnterGCFreeZone();
      }
      if( !FindNextFileW(handle,&d) )
         break;
   }
   FindClose(handle);
   hx::ExitGCFreeZone();
   return result;
#elif !defined(EPPC)
   const char *name = p.utf8_str();
   hx::EnterGCFreeZone();
   DIR *d = opendir(name);
   if( d == NULL )
   {
      hx::ExitGCFreeZone();
      hx::Throw(HX_CSTRING("Invalid directory"));
   }
   while( true )
   {
      struct dirent *e = readdir(d);
      if( e == NULL )
         break;
      if( e->d_name[0] == '.' && (e->d_name[1] == 0 || (e->d_name[1] == '.' && e->d_name[2] == 0)) )
         continue;
      hx::ExitGCFreeZone();
      result->push( String::create(e->d_name) );
      hx::EnterGCFreeZone();
   }
   closedir(d);
   hx::ExitGCFreeZone();
   return result;
#else
   return result;
#endif
}
'@
    if ($sysText -notmatch $readDirPattern) {
        throw "Could not locate _hx_std_sys_read_dir in $sysCpp"
    }
    $sysText = [regex]::Replace($sysText, $readDirPattern, $readDirReplacement, 1)
    $sysModified = $true
}

if (-not $sysText.Contains("PSYCH_UWP_FROMAPP_EXISTS")) {
    $existsPattern = '(?s)bool\s+_hx_std_sys_exists\(\s*String\s+path\s*\)\s*\{.*?\n\}'
    $existsReplacement = @'
bool _hx_std_sys_exists( String path )
{
   // PSYCH_UWP_FROMAPP_EXISTS
   #ifdef EPPC
   return true;
   #else

#ifdef NEKO_WINDOWS
   if (path == null()) return false;
   hx::strbuf wbuf;
   const wchar_t * wpath = path.wchar_str(&wbuf);
   if (!wpath || !*wpath) return false;
   hx::EnterGCFreeZone();
   bool result = false;
   #ifdef HX_WINRT
   {
      std::wstring norm = hx_winrt_norm_path(wpath);
      WIN32_FILE_ATTRIBUTE_DATA fad = {};
      result = GetFileAttributesExFromAppW(norm.c_str(), GetFileExInfoStandard, &fad) != FALSE;
   }
   if (!result)
   #endif
   result = GetFileAttributesW(wpath) != INVALID_FILE_ATTRIBUTES;
#else
   struct stat st;
   hx::EnterGCFreeZone();
   hx::strbuf buf;
   bool result = stat(path.utf8_str(&buf),&st) == 0;
#endif
   hx::ExitGCFreeZone();

   return result;
   #endif
}
'@
    if ($sysText -notmatch $existsPattern) {
        throw "Could not locate _hx_std_sys_exists in $sysCpp"
    }
    $sysText = [regex]::Replace($sysText, $existsPattern, $existsReplacement, 1)
    $sysModified = $true
}

if (-not $sysText.Contains("PSYCH_UWP_FROMAPP_STAT")) {
    $statPattern = '(?s)Dynamic\s+_hx_std_sys_stat\(\s*String\s+path\s*\)\s*\{.*?\n\}'
    $statReplacement = @'
Dynamic _hx_std_sys_stat( String path )
{
   // PSYCH_UWP_FROMAPP_STAT
   #ifdef EPPC
   return alloc_null();
   #else
   if (path == null())
      return null();
   hx::EnterGCFreeZone();
   bool err = false;
   #if defined(NEKO_WINDOWS)
      struct _stat s = {};
      hx::strbuf wbufStat;
      const wchar_t *wpathStat = path.wchar_str(&wbufStat);
      if (wpathStat && *wpathStat)
      {
         std::wstring norm =
         #ifdef HX_WINRT
            hx_winrt_norm_path(wpathStat);
            WIN32_FILE_ATTRIBUTE_DATA fad = {};
            if (GetFileAttributesExFromAppW(norm.c_str(), GetFileExInfoStandard, &fad))
            {
               s.st_mode = (fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ? _S_IFDIR : _S_IFREG;
               uint64_t sz64 = ((uint64_t)fad.nFileSizeHigh << 32) | (uint64_t)fad.nFileSizeLow;
               s.st_size = (sz64 > 0x7FFFFFFFULL) ? 0x7FFFFFFF : (_off_t)sz64;
               s.st_mtime = hx_winrt_filetime_to_timet(fad.ftLastWriteTime);
               s.st_ctime = hx_winrt_filetime_to_timet(fad.ftCreationTime);
               s.st_atime = hx_winrt_filetime_to_timet(fad.ftLastAccessTime);
               s.st_nlink = 1;
               err = false;
            }
            else
            {
               err = (_wstat(norm.c_str(), &s) != 0);
            }
         #else
            std::wstring(wpathStat);
            err = (_wstat(norm.c_str(), &s) != 0);
         #endif
      }
      else
      {
         err = true;
      }
   #else
      struct stat s;
      hx::strbuf buf;
      err = stat(path.utf8_str(&buf),&s);
   #endif

   hx::ExitGCFreeZone();
   if (err)
      return null();
   hx::Anon o = hx::Anon_obj::Create();

   STATF(gid);
   STATF(uid);
   STATF(atime);
   STATF(mtime);
   STATF(ctime);
   STATF(dev);
   STATF(ino);
   STATF(mode);
   STATF(nlink);
   STATF(rdev);
   STATF(size);
   STATF(mode);

   return o;
   #endif
}
'@
    if ($sysText -notmatch $statPattern) {
        throw "Could not locate _hx_std_sys_stat in $sysCpp"
    }
    $sysText = [regex]::Replace($sysText, $statPattern, $statReplacement, 1)
    $sysModified = $true
}

if (-not $sysText.Contains("PSYCH_UWP_FROMAPP_FILE_TYPE")) {
    $ftPattern = '(?s)String\s+_hx_std_sys_file_type\(\s*String\s+path\s*\)\s*\{.*?\n\}'
    $ftReplacement = @'
String _hx_std_sys_file_type( String path )
{
   // PSYCH_UWP_FROMAPP_FILE_TYPE
   if (path==null())
      return String();
   #ifdef EPPC
   return String();
   #else
   hx::EnterGCFreeZone();
   bool err = false;
   #if defined(NEKO_WINDOWS)
      struct _stat s = {};
      hx::strbuf wbufType;
      const wchar_t *wpathType = path.wchar_str(&wbufType);
      if (wpathType && *wpathType)
      {
         std::wstring norm =
         #ifdef HX_WINRT
            hx_winrt_norm_path(wpathType);
            WIN32_FILE_ATTRIBUTE_DATA fad = {};
            if (GetFileAttributesExFromAppW(norm.c_str(), GetFileExInfoStandard, &fad))
            {
               hx::ExitGCFreeZone();
               return (fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ? HX_CSTRING("dir") : HX_CSTRING("file");
            }
            err = (_wstat(norm.c_str(), &s) != 0);
         #else
            std::wstring(wpathType);
            err = (_wstat(norm.c_str(), &s) != 0);
         #endif
      }
      else
      {
         err = true;
      }
   #else
      struct stat s;
      hx::strbuf buf;
      err = stat(path.utf8_str(&buf),&s);
   #endif
   hx::ExitGCFreeZone();
   if (err)
      return String();

   if( s.st_mode & S_IFREG )
      return HX_CSTRING("file");
   if( s.st_mode & S_IFDIR )
      return HX_CSTRING("dir");
   if( s.st_mode & S_IFCHR )
      return HX_CSTRING("char");
#ifndef NEKO_WINDOWS
   if( s.st_mode & S_IFLNK )
      return HX_CSTRING("symlink");
   if( s.st_mode & S_IFBLK )
      return HX_CSTRING("block");
   if( s.st_mode & S_IFIFO )
      return HX_CSTRING("fifo");
   if( s.st_mode & S_IFSOCK )
      return HX_CSTRING("sock");
#endif
   return String();
   #endif
}
'@
    if ($sysText -notmatch $ftPattern) {
        throw "Could not locate _hx_std_sys_file_type in $sysCpp"
    }
    $sysText = [regex]::Replace($sysText, $ftPattern, $ftReplacement, 1)
    $sysModified = $true
}

if ($sysModified) {
    [System.IO.File]::WriteAllText($sysCpp, $sysText, [System.Text.UTF8Encoding]::new($false))
    Write-Host "[Patched] $sysCpp -> fixed HX_WINRT read_dir overrun + added Direct-USB FromAppW support"
}

if (-not $sysText.Contains("PSYCH_UWP_FROMAPP_DIR_OPS")) {
    $createDirPattern = '(?s)bool\s+_hx_std_sys_create_dir\(\s*String\s+path,\s*int\s+mode\s*\)\s*\{.*?\n\}'
    $createDirReplacement = @'
bool _hx_std_sys_create_dir( String path, int mode )
{
   // PSYCH_UWP_FROMAPP_DIR_OPS
   #ifdef EPPC
   return true;
   #else
#ifdef NEKO_WINDOWS
   const wchar_t * wpath = path.wchar_str();
   hx::EnterGCFreeZone();
   bool err = _wmkdir(wpath);
   #ifdef HX_WINRT
   if (err && wpath && *wpath)
   {
      std::wstring norm = hx_winrt_norm_path(wpath);
      if (CreateDirectoryFromAppW(norm.c_str(), NULL) || GetLastError() == ERROR_ALREADY_EXISTS)
         err = false;
   }
   #endif
#else
   hx::EnterGCFreeZone();
   hx::strbuf buf;
   bool err = mkdir(path.utf8_str(&buf), mode);
#endif
   hx::ExitGCFreeZone();
   return !err;
   #endif
}
'@
    if ($sysText -match $createDirPattern) {
        $sysText = [regex]::Replace($sysText, $createDirPattern, $createDirReplacement, 1)
        $sysModified = $true
    }

    $delPattern = '(?s)void\s+_hx_std_file_delete\(\s*String\s+path\s*\)\s*\{.*?\n\}'
    $delReplacement = @'
void _hx_std_file_delete( String path )
{
   #ifndef EPPC
   hx::EnterGCFreeZone();

   bool err = false;
   #if defined(NEKO_WINDOWS) && defined(HX_SMART_STRINGS)
   if (path.isUTF16Encoded())
      err = _wunlink(path.wchar_str());
   else
   #endif
   {
      hx::strbuf buf;
      err = unlink(path.utf8_str(&buf));
   }
   #ifdef HX_WINRT
   if (err && path != null())
   {
      hx::strbuf wbuf;
      std::wstring norm = hx_winrt_norm_path(path.wchar_str(&wbuf));
      if (norm.empty()) {
         hx::strbuf ubuf;
         norm = hx_winrt_utf8_to_norm(path.utf8_str(&ubuf));
      }
      if (!norm.empty() && DeleteFileFromAppW(norm.c_str()))
         err = false;
   }
   #endif

   hx::ExitGCFreeZone();

   if (err)
      hx::Throw( HX_CSTRING("Could not delete ") + path );
   #endif
}
'@
    if ($sysText -match $delPattern) {
        $sysText = [regex]::Replace($sysText, $delPattern, $delReplacement, 1)
        $sysModified = $true
    }

    $rmDirPattern = '(?s)void\s+_hx_std_sys_remove_dir\(\s*String\s+path\s*\)\s*\{.*?\n\}'
    $rmDirReplacement = @'
void _hx_std_sys_remove_dir( String path )
{
   #ifdef EPPC
   return true;
   #else
   hx::EnterGCFreeZone();

   bool ok = false;

   #if defined(NEKO_WINDOWS) && defined(HX_SMART_STRINGS)
   if (path.isUTF16Encoded())
   {
      ok = _wrmdir(path.wchar_str()) == 0;
   }
   else
   #endif
   {
      hx::strbuf buf;
      ok = rmdir(path.utf8_str(&buf)) == 0;
   }
   #ifdef HX_WINRT
   if (!ok && path != null())
   {
      hx::strbuf wbuf;
      std::wstring norm = hx_winrt_norm_path(path.wchar_str(&wbuf));
      if (norm.empty()) {
         hx::strbuf ubuf;
         norm = hx_winrt_utf8_to_norm(path.utf8_str(&ubuf));
      }
      if (!norm.empty() && RemoveDirectoryFromAppW(norm.c_str()))
         ok = true;
   }
   #endif

   hx::ExitGCFreeZone();
   if (!ok)
      hx::Throw(HX_CSTRING("Could not remove directory"));
   #endif
}
'@
    if ($sysText -match $rmDirPattern) {
        $sysText = [regex]::Replace($sysText, $rmDirPattern, $rmDirReplacement, 1)
        $sysModified = $true
    }

    $renPattern = '(?s)void\s+_hx_std_sys_rename\(\s*String\s+path,\s*String\s+newname\s*\)\s*\{.*?\n\}'
    $renReplacement = @'
void  _hx_std_sys_rename( String path, String newname )
{
   hx::EnterGCFreeZone();

   hx::strbuf buf0;
   hx::strbuf buf1;
   #ifdef NEKO_WINDOWS
   const wchar_t *w0 = path.wchar_str(&buf0);
   const wchar_t *w1 = newname.wchar_str(&buf1);
   bool err = _wrename(w0, w1);
   #ifdef HX_WINRT
   if (err && w0 && w1)
   {
      std::wstring n0 = hx_winrt_norm_path(w0);
      std::wstring n1 = hx_winrt_norm_path(w1);
      if (MoveFileFromAppW(n0.c_str(), n1.c_str()))
         err = false;
   }
   #endif
   #else
   bool err = rename(path.utf8_str(&buf0),newname.utf8_str(&buf1));
   #endif

   hx::ExitGCFreeZone();

   if (err)
      hx::Throw(HX_CSTRING("Could not rename"));
}
'@
    if ($sysText -match $renPattern) {
        $sysText = [regex]::Replace($sysText, $renPattern, $renReplacement, 1)
        $sysModified = $true
    }

    if ($sysModified) {
        [System.IO.File]::WriteAllText($sysCpp, $sysText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $sysCpp -> added CreateDirectoryFromAppW/DeleteFileFromAppW/RemoveDirectoryFromAppW/MoveFileFromAppW"
    }
} else {
    Write-Host "[Already Patched] $sysCpp"
}

# ============================================================================
# 2. Patch HXCPP File.cpp:
#    - Route _wfopen calls on HX_WINRT through hx_winrt_wfopen_fromapp
#      (_wfopen first, falling back to CreateFile2FromAppW + broker handle fallback + 64KB buffer)
# ============================================================================
$fileText = [System.IO.File]::ReadAllText($fileCpp)
if ($fileText.Contains("PSYCH_UWP_FROMAPP_FILE") -and -not $fileText.Contains("PSYCH_UWP_FROMAPP_FILE_V5")) {
    if (Test-Path (Join-Path $hxcppRoot ".git")) {
        & git -C $hxcppRoot checkout -- "src/hx/libs/std/File.cpp"
        Write-Host "[Reset] Restored clean File.cpp from git before applying V5 patch"
        $fileText = [System.IO.File]::ReadAllText($fileCpp)
    }
}
if (-not $fileText.Contains("PSYCH_UWP_FROMAPP_FILE_V5")) {
    $fileHelper = @'
#ifdef NEKO_WINDOWS
#   include <windows.h>
#   ifdef HX_WINRT
#      include <fileapifromapp.h>
#      include <io.h>
#      include <fcntl.h>
#      include <string>
extern "C" {
typedef void* (*PsychUwpBrokerOpenHandleFn)(const wchar_t*, unsigned long, unsigned long, unsigned long);
extern PsychUwpBrokerOpenHandleFn g_psych_uwp_broker_open_fn;
}
static FILE *hx_winrt_wfopen_fromapp(const wchar_t *wpath, const wchar_t *wmode)
{
   if (!wpath || !*wpath || !wmode || !*wmode) return 0;

   DWORD access = GENERIC_READ;
   DWORD disp = OPEN_EXISTING;
   int osfFlags = _O_RDONLY;
   bool hasW = false, hasA = false, hasPlus = false, hasB = false;
   for (const wchar_t *p = wmode; *p; ++p)
   {
      if (*p == L'w') hasW = true;
      else if (*p == L'a') hasA = true;
      else if (*p == L'+') hasPlus = true;
      else if (*p == L'b') hasB = true;
   }
   if (hasW)
   {
      access = hasPlus ? (GENERIC_READ | GENERIC_WRITE) : GENERIC_WRITE;
      disp = CREATE_ALWAYS;
      osfFlags = hasPlus ? _O_RDWR : _O_WRONLY;
   }
   else if (hasA)
   {
      access = (GENERIC_READ | GENERIC_WRITE);
      disp = OPEN_ALWAYS;
      osfFlags = (hasPlus ? _O_RDWR : _O_WRONLY) | _O_APPEND;
   }
   else if (hasPlus)
   {
      access = (GENERIC_READ | GENERIC_WRITE);
      disp = OPEN_EXISTING;
      osfFlags = _O_RDWR;
   }
   osfFlags |= (hasB ? _O_BINARY : _O_TEXT);

   const bool isReadOnly = (!hasW && !hasA && !hasPlus);
   const bool isDriveAbs = (wpath[0] != 0 && wpath[1] == L':' && (wpath[2] == L'\\' || wpath[2] == L'/'));
   if (!isReadOnly || !isDriveAbs)
   {
      FILE *fpLocal = _wfopen(wpath, wmode);
      if (fpLocal)
      {
         if (isReadOnly) setvbuf(fpLocal, NULL, _IOFBF, 262144);
         return fpLocal;
      }
   }

   std::wstring norm(wpath);
   for (size_t i = 0; i < norm.size(); ++i)
   {
      if (norm[i] == L'/') norm[i] = L'\\';
   }

   CREATEFILE2_EXTENDED_PARAMETERS ext = {};
   ext.dwSize = sizeof(ext);
   ext.dwFileAttributes = FILE_ATTRIBUTE_NORMAL;
   ext.dwFileFlags = FILE_FLAG_SEQUENTIAL_SCAN;
   static const DWORD shareAttempts[3] = {
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      FILE_SHARE_READ | FILE_SHARE_WRITE,
      FILE_SHARE_READ
   };
   HANDLE h = CreateFile2FromAppW(norm.c_str(), access, shareAttempts[0], disp, &ext);
   DWORD lastErr = (h == INVALID_HANDLE_VALUE) ? GetLastError() : ERROR_SUCCESS;
   for (int i = 1; i < 3 && h == INVALID_HANDLE_VALUE && (lastErr == ERROR_SHARING_VIOLATION || lastErr == ERROR_ACCESS_DENIED); ++i)
   {
      h = CreateFile2FromAppW(norm.c_str(), access, shareAttempts[i], disp, &ext);
      lastErr = (h == INVALID_HANDLE_VALUE) ? GetLastError() : ERROR_SUCCESS;
   }
   if (h == INVALID_HANDLE_VALUE && lastErr == ERROR_ACCESS_DENIED && g_psych_uwp_broker_open_fn)
   {
      h = (HANDLE)g_psych_uwp_broker_open_fn(norm.c_str(), (unsigned long)access, (unsigned long)FILE_SHARE_READ, (unsigned long)disp);
   }
   if (h == INVALID_HANDLE_VALUE)
   {
      if (isReadOnly && isDriveAbs)
      {
         FILE *fpFallback = _wfopen(wpath, wmode);
         if (fpFallback)
         {
            setvbuf(fpFallback, NULL, _IOFBF, 262144);
            return fpFallback;
         }
      }
      return 0;
   }

   int fd = _open_osfhandle((intptr_t)h, osfFlags);
   if (fd == -1)
   {
      CloseHandle(h);
      return 0;
   }
   FILE *fp = _wfdopen(fd, wmode);
   if (!fp)
   {
      _close(fd);
      return 0;
   }
   if (isReadOnly)
   {
      setvbuf(fp, NULL, _IOFBF, 262144);
   }
   return fp;
}
#      define HX_WFOPEN_CALL(p, m) hx_winrt_wfopen_fromapp((p), (m))
#   else
#      define HX_WFOPEN_CALL(p, m) _wfopen((p), (m))
#   endif
#endif
// PSYCH_UWP_FROMAPP_FILE_V5
'@
    $winAnchorPattern = '#ifdef\s+NEKO_WINDOWS\s*#\s*include\s*<windows\.h>\s*#endif'
    if ($fileText -notmatch $winAnchorPattern) {
        throw "Could not find NEKO_WINDOWS <windows.h> block in $fileCpp"
    }
    $fileText = [regex]::Replace($fileText, $winAnchorPattern, $fileHelper.Trim(), 1)
    $fileText = $fileText.Replace("_wfopen(fname.wchar_str(&buf0),r.wchar_str(&buf1))", "HX_WFOPEN_CALL(fname.wchar_str(&buf0),r.wchar_str(&buf1))")
    $fileText = $fileText.Replace("_wfopen(name.wchar_str(&buf), L`"rb`")", "HX_WFOPEN_CALL(name.wchar_str(&buf), L`"rb`")")
    [System.IO.File]::WriteAllText($fileCpp, $fileText, [System.Text.UTF8Encoding]::new($false))
    Write-Host "[Patched] $fileCpp -> added Direct-USB CreateFile2FromAppW + broker fallback for File.getContent/getBytes/open"
} else {
    Write-Host "[Already Patched] $fileCpp"
}

if (Test-Path "export\release\winrt\obj") {
    foreach ($objName in @("Sys.obj", "File.obj")) {
        Get-ChildItem -Path "export\release\winrt\obj" -Recurse -Filter $objName -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item -Force $_.FullName
            Write-Host "[Removed stale obj] $($_.FullName)"
        }
    }
}

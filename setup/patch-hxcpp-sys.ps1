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
if (-not (Test-Path $sysCpp)) {
    throw "Sys.cpp not found at $sysCpp"
}

$text = [System.IO.File]::ReadAllText($sysCpp)

if (-not $text.Contains("PSYCH_UWP_SAFE_READ_DIR")) {
    $pattern = '(?s)Array<String>\s+_hx_std_sys_read_dir\(\s*String\s+p\s*\)\s*\{.*?\n\}'
    $replacement = @'
Array<String> _hx_std_sys_read_dir( String p )
{
   // PSYCH_UWP_SAFE_READ_DIR: Fix upstream HXCPP HX_WINRT heap buffer overrun
   // where std::string searchPath wrote "/*.*\0" 5 bytes past allocation into LFH headers (0xC0000374)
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
   if (!searchPath.empty() && searchPath.back() != L'\\')
      searchPath.push_back(L'\\');
   searchPath += L"*";

   WIN32_FIND_DATAW d = {};
   hx::EnterGCFreeZone();
   HANDLE handle = FindFirstFileExW(searchPath.c_str(), FindExInfoBasic, &d, FindExSearchNameMatch, NULL, 0);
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

    if ($text -notmatch $pattern) {
        throw "Could not locate _hx_std_sys_read_dir in $sysCpp"
    }
    # Ensure <string> is always included on NEKO_WINDOWS
    if (-not $text.Contains("#include <string>`r`n// PSYCH_UWP_STRING_INC") -and -not $text.Contains("#include <string>`n// PSYCH_UWP_STRING_INC")) {
        $text = "#include <string>`r`n// PSYCH_UWP_STRING_INC`r`n" + $text
    }
    $patched = [regex]::Replace($text, $pattern, $replacement, 1)
    [System.IO.File]::WriteAllText($sysCpp, $patched, [System.Text.UTF8Encoding]::new($false))
    Write-Host "[Patched] $sysCpp -> fixed HX_WINRT _hx_std_sys_read_dir heap buffer overrun"
} else {
    Write-Host "[Already Patched] $sysCpp"
}

if (Test-Path "export\release\winrt\obj") {
    Get-ChildItem -Path "export\release\winrt\obj" -Recurse -Filter "Sys.obj" -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -Force $_.FullName
        Write-Host "[Removed stale obj] $($_.FullName)"
    }
}

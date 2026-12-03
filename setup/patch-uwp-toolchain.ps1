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

$limeRoot = Get-HaxelibPath "lime"
$hxcppRoot = Get-HaxelibPath "hxcpp"

Write-Host "Lime root : $limeRoot"
Write-Host "HXCPP root: $hxcppRoot"

# 1. Patch Lime SDL WinRT config: replace removed XAudio2 driver with WASAPI
$sdlWinrtCfg = Join-Path $limeRoot "project\lib\sdl\include\configs\winrt\SDL_config.h"
if (Test-Path $sdlWinrtCfg) {
    $cfgText = [System.IO.File]::ReadAllText($sdlWinrtCfg)
    if ($cfgText -match "SDL_AUDIO_DRIVER_XAUDIO2") {
        $cfgText = $cfgText -replace "#define\s+SDL_AUDIO_DRIVER_XAUDIO2\s+1", "#define SDL_AUDIO_DRIVER_WASAPI`t1"
        [System.IO.File]::WriteAllText($sdlWinrtCfg, $cfgText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $sdlWinrtCfg -> enabled SDL_AUDIO_DRIVER_WASAPI"
    }
}

# 2. Patch Lime SDL files.xml & SDL_winrtgamebar.cpp:
#    - compile SDL_wasapi.c alongside SDL_wasapi_winrt.cpp on winrt
#    - fix __FIEventHandler_1_IInspectable -> ABI::Windows::Foundation::IEventHandler<IInspectable*> for Win10/11 C++ SDK
$sdlGameBarCpp = Join-Path $limeRoot "project\lib\sdl\src\video\winrt\SDL_winrtgamebar.cpp"
if (Test-Path $sdlGameBarCpp) {
    $gbText = [System.IO.File]::ReadAllText($sdlGameBarCpp)
    if ($gbText.Contains("__FIEventHandler_1_IInspectable")) {
        $gbText = $gbText.Replace("__FIEventHandler_1_IInspectable", "ABI::Windows::Foundation::IEventHandler<IInspectable *>")
        [System.IO.File]::WriteAllText($sdlGameBarCpp, $gbText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $sdlGameBarCpp -> fixed IEventHandler<IInspectable*> ABI type"
    }
}

$sdlFilesXml = Join-Path $limeRoot "project\lib\sdl\files.xml"
if (Test-Path $sdlFilesXml) {
    $filesText = [System.IO.File]::ReadAllText($sdlFilesXml)
    $targetLine = '<file name="${NATIVE_TOOLKIT_PATH}/sdl/src/audio/wasapi/SDL_wasapi_winrt.cpp" />'
    $wasapiCore = '<file name="${NATIVE_TOOLKIT_PATH}/sdl/src/audio/wasapi/SDL_wasapi.c" />'
    if ($filesText.Contains($targetLine) -and -not ($filesText -match 'SDL_wasapi\.c"\s*/>\s*\r?\n\s*<file name="\$\{NATIVE_TOOLKIT_PATH\}/sdl/src/audio/wasapi/SDL_wasapi_winrt\.cpp"')) {
        $filesText = $filesText.Replace($targetLine, "$wasapiCore`r`n            $targetLine")
        [System.IO.File]::WriteAllText($sdlFilesXml, $filesText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $sdlFilesXml -> added SDL_wasapi.c to winrt section"
    }
}

# 3. Patch Lime Build.xml, include.xml, and lib/harfbuzz/files.xml:
#    - link xinputuap.lib instead of desktop Xinput.lib on winrt
#    - enable LIME_HARFBUZZ on winrt (fixes 0xC0000005 NULL lime_hb_ft_font_create_referenced crash when rendering text!)
#    - disable Win32 Uniscribe/DirectWrite/mmap in HarfBuzz on winrt and map C++/CX 'generic' keyword via __identifier(generic)
#    - unset lime-curl on winrt so zero NULL CFFI pointers remain
$limeIncludeXml = Join-Path $limeRoot "include.xml"
if (Test-Path $limeIncludeXml) {
    $incText = [System.IO.File]::ReadAllText($limeIncludeXml)
    $oldCurlDef = '<define name="lime-curl" unless="lime-console || lime-switch || emscripten || flash || html5" />'
    $newCurlDef = '<define name="lime-curl" unless="lime-console || lime-switch || emscripten || flash || html5 || winrt" />'
    if ($incText.Contains($oldCurlDef)) {
        $incText = $incText.Replace($oldCurlDef, $newCurlDef)
        [System.IO.File]::WriteAllText($limeIncludeXml, $incText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $limeIncludeXml -> disabled lime-curl define on winrt"
    }
}

$limeBuildXml = Join-Path $limeRoot "project\Build.xml"
if (Test-Path $limeBuildXml) {
    $buildText = [System.IO.File]::ReadAllText($limeBuildXml)
    $modifiedBuild = $false

    if ($buildText.Contains('<lib name="Xinput.lib" if="winrt" />')) {
        $buildText = $buildText.Replace('<lib name="Xinput.lib" if="winrt" />', '<lib name="xinputuap.lib" if="winrt" />')
        $modifiedBuild = $true
    }
    if ($buildText.Contains('<set name="LIME_HARFBUZZ" value="1" unless="winrt" />')) {
        $buildText = $buildText.Replace('<set name="LIME_HARFBUZZ" value="1" unless="winrt" />', '<set name="LIME_HARFBUZZ" value="1" />')
        $modifiedBuild = $true
    }
    if ($buildText.Contains('<compilerflag value="-DLIME_HARFBUZZ" />') -and -not $buildText.Contains('__identifier(generic)')) {
        $buildText = $buildText.Replace('<compilerflag value="-DLIME_HARFBUZZ" />', "<compilerflag value=`"-DLIME_HARFBUZZ`" />`r`n`t`t`t`t<compilerflag value=`"-Dgeneric=__identifier(generic)`" if=`"winrt`" />")
        $modifiedBuild = $true
    }
    if ($buildText.Contains('<lib name="usp10.lib" if="LIME_HARFBUZZ" />')) {
        $buildText = $buildText.Replace('<lib name="usp10.lib" if="LIME_HARFBUZZ" />', '<lib name="usp10.lib" if="LIME_HARFBUZZ" unless="winrt" />')
        $buildText = $buildText.Replace('<lib name="rpcrt4.lib" if="LIME_HARFBUZZ" />', '<lib name="rpcrt4.lib" if="LIME_HARFBUZZ" unless="winrt" />')
        $modifiedBuild = $true
    }

    if ($modifiedBuild) {
        [System.IO.File]::WriteAllText($limeBuildXml, $buildText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $limeBuildXml -> enabled LIME_HARFBUZZ & xinputuap.lib on winrt"
    }
}

$hbFilesXml = Join-Path $limeRoot "project\lib\harfbuzz\files.xml"
if (Test-Path $hbFilesXml) {
    $hbText = [System.IO.File]::ReadAllText($hbFilesXml)
    $hbModified = $false

    if (-not $hbText.Contains("-DHB_NO_MMAP")) {
        $hbText = $hbText.Replace('<compilerflag value="-DHB_NO_MT" />', "<compilerflag value=`"-DHB_NO_MT`" />`r`n`t`t<compilerflag value=`"-DHB_NO_MMAP`" if=`"winrt`" />`r`n`t`t<compilerflag value=`"-Dgeneric=__identifier(generic)`" if=`"winrt`" />")
        $hbText = $hbText.Replace('<compilerflag value="-DHAVE_UNISCRIBE" if="windows" />', '<compilerflag value="-DHAVE_UNISCRIBE" if="windows" unless="winrt" />')
        $hbText = $hbText.Replace('<compilerflag value="-DHAVE_DIRECTWRITE" if="windows HXCPP_M64" />', '<compilerflag value="-DHAVE_DIRECTWRITE" if="windows HXCPP_M64" unless="winrt" />')
        $hbText = $hbText.Replace('<file name="${NATIVE_TOOLKIT_PATH}/harfbuzz/src/hb-uniscribe.cc" if="windows" />', '<file name="${NATIVE_TOOLKIT_PATH}/harfbuzz/src/hb-uniscribe.cc" if="windows" unless="winrt" />')
        $hbText = $hbText.Replace('<file name="${NATIVE_TOOLKIT_PATH}/harfbuzz/src/hb-directwrite.cc" if="windows HXCPP_M64" />', '<file name="${NATIVE_TOOLKIT_PATH}/harfbuzz/src/hb-directwrite.cc" if="windows HXCPP_M64" unless="winrt" />')
        $hbModified = $true
    }

    if ($hbModified) {
        [System.IO.File]::WriteAllText($hbFilesXml, $hbText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $hbFilesXml -> configured portable FreeType+OT HarfBuzz build for winrt"
    }
}

# 4. Patch Lime src/system/Locale.cpp: replace banned Win32 GetLocaleInfoA with UWP GetLocaleInfoEx
$localeCpp = Join-Path $limeRoot "project\src\system\Locale.cpp"
if (Test-Path $localeCpp) {
    $locContent = @'
#include <system/Locale.h>

#if defined(HX_WINDOWS)
#include <windows.h>
#elif defined(HX_LINUX)
#include <stdlib.h>
#include <string.h>
#include <clocale>
#endif

namespace lime {

	std::string* Locale::GetSystemLocale () {

		#if defined(HX_WINRT)

		WCHAR langW[16] = {0};
		WCHAR ctryW[16] = {0};
		char language[16] = {0};
		char country[16] = {0};

		if (GetLocaleInfoEx (LOCALE_NAME_USER_DEFAULT, LOCALE_SISO639LANGNAME, langW, 16) > 0) {
			WideCharToMultiByte (CP_UTF8, 0, langW, -1, language, sizeof(language), NULL, NULL);
		} else {
			language[0] = 'e'; language[1] = 'n'; language[2] = 0;
		}

		if (GetLocaleInfoEx (LOCALE_NAME_USER_DEFAULT, LOCALE_SISO3166CTRYNAME, ctryW, 16) > 0) {
			WideCharToMultiByte (CP_UTF8, 0, ctryW, -1, country, sizeof(country), NULL, NULL);
		} else {
			country[0] = 'U'; country[1] = 'S'; country[2] = 0;
		}

		return new std::string (std::string (language) + "_" + std::string (country));

		#elif defined(HX_WINDOWS)

		char language[5] = {0};
		char country[5] = {0};

		GetLocaleInfoA (LOCALE_USER_DEFAULT, LOCALE_SISO639LANGNAME, language, sizeof (language) / sizeof (char));
		GetLocaleInfoA (LOCALE_USER_DEFAULT, LOCALE_SISO3166CTRYNAME, country, sizeof (country) / sizeof (char));

		std::string* locale = new std::string (std::string (language) + "_" + std::string (country));
		return locale;

		#elif defined(HX_LINUX)

		const char* locale = getenv ("LANG");
		if (!locale) { locale = setlocale (LC_ALL, ""); }
		if (locale) { return new std::string (locale); }
		return 0;

		#else

		return 0;

		#endif

	}

}
'@
    [System.IO.File]::WriteAllText($localeCpp, $locContent, [System.Text.UTF8Encoding]::new($false))
    Write-Host "[Patched] $localeCpp -> replaced GetLocaleInfoA with UWP GetLocaleInfoEx"
}

# 5. Patch Lime src/system/System.cpp: guard desktop WMI headers (<wbemidl.h>, <comutil.h>, wbemuuid.lib) out of HX_WINRT
$systemCpp = Join-Path $limeRoot "project\src\system\System.cpp"
if (Test-Path $systemCpp) {
    $sysText = [System.IO.File]::ReadAllText($systemCpp)
    if ($sysText.StartsWith("#ifdef HX_WINDOWS")) {
        $oldHeader = @"
#ifdef HX_WINDOWS
#define _WIN32_DCOM
#include <iostream>
#include <wbemidl.h>
#include <comutil.h>
#pragma comment(lib, "wbemuuid.lib")
#include <Windows.h>
#endif
"@
        $newHeader = @"
#if defined(HX_WINDOWS) && !defined(HX_WINRT)
#define _WIN32_DCOM
#include <iostream>
#include <wbemidl.h>
#include <comutil.h>
#pragma comment(lib, "wbemuuid.lib")
#include <Windows.h>
#elif defined(HX_WINRT)
#include <Windows.h>
#endif
"@
        $sysText = $sysText -replace "^#ifdef HX_WINDOWS[\s\S]*?#include <Windows\.h>\r?\n#endif", $newHeader
        [System.IO.File]::WriteAllText($systemCpp, $sysText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $systemCpp -> guarded desktop WMI headers out of HX_WINRT"
    }
}

# 6. Patch Lime src/backend/sdl/SDLSystem.cpp:
#    - Guard <shlobj.h> on !HX_WINRT
#    - Use ApplicationData::Current->LocalFolder instead of restricted HomeGroup/DocumentsLibrary on Xbox
#    - Route FILE_HANDLE through SDL_RWops on HX_WINRT so packaged UWP assets load reliably on Xbox Series
$sdlSystemCpp = Join-Path $limeRoot "project\src\backend\sdl\SDLSystem.cpp"
if (Test-Path $sdlSystemCpp) {
    $sdlSysText = [System.IO.File]::ReadAllText($sdlSystemCpp)
    $sdlSysText = $sdlSysText.Replace("#include <shlobj.h>", "#ifndef HX_WINRT`r`n#include <shlobj.h>`r`n#endif")
    $sdlSysText = $sdlSysText.Replace("Windows::Storage::KnownFolders::HomeGroup", "Windows::Storage::ApplicationData::Current->LocalFolder")
    $sdlSysText = $sdlSysText.Replace("Windows::Storage::KnownFolders::DocumentsLibrary", "Windows::Storage::ApplicationData::Current->LocalFolder")
    $sdlSysText = $sdlSysText.Replace("#ifndef HX_WINDOWS", "#if !defined(HX_WINDOWS) || defined(HX_WINRT)")
    [System.IO.File]::WriteAllText($sdlSystemCpp, $sdlSysText, [System.Text.UTF8Encoding]::new($false))
    Write-Host "[Patched] $sdlSystemCpp -> Xbox LocalFolder & SDL_RWops asset I/O enabled for HX_WINRT"
}

# 6b. Patch Lime OpenGLBindings.cpp, OpenGLExtensions.h, and SDLWindow.cpp:
#     Fix fatal Xbox crash (0xC0000005 at RIP=0x0 calling glGetString(GL_VERSION)):
#     OpenGLBindings::Init() previously had '#ifdef HX_WINRT return true;' which exited BEFORE loading any GLES/EGL pointers!
$oglBindingsCpp = Join-Path $limeRoot "project\src\graphics\opengl\OpenGLBindings.cpp"
if (Test-Path $oglBindingsCpp) {
    $oglText = [System.IO.File]::ReadAllText($oglBindingsCpp)
    $buggyWinrtBlock = @"
			#ifdef HX_WINRT
			return true;
			#else
"@
    $fixedWinrtBlock = @"
			#ifdef HX_WINRT
			OpenGLBindings::eglHandle = (void*)LoadPackagedLibrary (L"libEGL.dll", 0);
			OpenGLBindings::handle = (void*)LoadPackagedLibrary (L"libGLESv2.dll", 0);

			if (!OpenGLBindings::eglHandle || !OpenGLBindings::handle) {

				result = false;
				return result;

			}
			#else
"@
    if ($oglText -match "#ifdef HX_WINRT\s+return true;\s+#else") {
        $oglText = [regex]::Replace($oglText, "#ifdef HX_WINRT\s+return true;\s+#else", $fixedWinrtBlock.Trim())
        [System.IO.File]::WriteAllText($oglBindingsCpp, $oglText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $oglBindingsCpp -> LoadPackagedLibrary(libEGL/libGLESv2) and load all OpenGL ES pointers on HX_WINRT"
    }
}

$oglExtH = Join-Path $limeRoot "project\src\graphics\opengl\OpenGLExtensions.h"
if (Test-Path $oglExtH) {
    $extText = [System.IO.File]::ReadAllText($oglExtH)
    $oldOglExt = '*(void **)&lime::func = (void *)SDL_GL_GetProcAddress(#func);\'
    $newOglExt = "*(void **)&lime::func = (void *)SDL_GL_GetProcAddress(#func);\`r`n      if (!lime::func && lime::OpenGLBindings::handle) *(void **)&lime::func = (void *)GetProcAddress((HMODULE)lime::OpenGLBindings::handle, #func);\"
    if ($extText.Contains($oldOglExt) -and -not $extText.Contains("GetProcAddress((HMODULE)lime::OpenGLBindings::handle")) {
        $extText = $extText.Replace($oldOglExt, $newOglExt)
        [System.IO.File]::WriteAllText($oglExtH, $extText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $oglExtH -> added direct libGLESv2.dll GetProcAddress fallback for OGL_EXT"
    }
}

$sdlWindowCpp = Join-Path $limeRoot "project\src\backend\sdl\SDLWindow.cpp"
if (Test-Path $sdlWindowCpp) {
    $winText = [System.IO.File]::ReadAllText($sdlWindowCpp)
    if ($winText.Contains("#elif defined(IPHONE) || defined(APPLETV)") -and -not $winText.Contains("defined(APPLETV) || defined(HX_WINRT)")) {
        $winText = $winText.Replace("#elif defined(IPHONE) || defined(APPLETV)", "#elif defined(IPHONE) || defined(APPLETV) || defined(HX_WINRT)")
        [System.IO.File]::WriteAllText($sdlWindowCpp, $winText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $sdlWindowCpp -> query ANGLE defaultFramebuffer/defaultRenderbuffer on HX_WINRT"
    }
}

# 7. Patch HXCPP msvc-toolchain.xml:
#    - Ensure /ZW uses /MD dynamic UWP CRT
#    - Link WindowsApp.lib instead of desktop user32.lib/kernel32.lib so Xbox Series OS loads API sets cleanly
$msvcToolchain = Join-Path $hxcppRoot "toolchain\msvc-toolchain.xml"
if (Test-Path $msvcToolchain) {
    $tcText = [System.IO.File]::ReadAllText($msvcToolchain)
    $modified = $false

    if ($tcText.Contains('<set name="ABI" value="-ZW" unless="ABI" />')) {
        $tcText = $tcText.Replace('<set name="ABI" value="-ZW" unless="ABI" />', '<set name="ABI" value="-ZW -MD" unless="ABI" />')
        $modified = $true
    }

    $winrtLinkerPattern = '(<linker id="exe" exe="link\.exe" if="winrt">[\s\S]*?)<flag value="user32\.lib"/>'
    if ($tcText -match $winrtLinkerPattern) {
        $uwpLinkerFlags = @(
            '<flag value="WindowsApp.lib"/>',
            '  <flag value="-NODEFAULTLIB:kernel32.lib"/>',
            '  <flag value="-NODEFAULTLIB:user32.lib"/>',
            '  <flag value="-NODEFAULTLIB:gdi32.lib"/>',
            '  <flag value="-NODEFAULTLIB:winspool.lib"/>',
            '  <flag value="-NODEFAULTLIB:comdlg32.lib"/>',
            '  <flag value="-NODEFAULTLIB:advapi32.lib"/>',
            '  <flag value="-NODEFAULTLIB:shell32.lib"/>',
            '  <flag value="-NODEFAULTLIB:ole32.lib"/>',
            '  <flag value="-NODEFAULTLIB:oleaut32.lib"/>',
            '  <flag value="-NODEFAULTLIB:uuid.lib"/>'
        ) -join "`r`n"
        $tcText = [regex]::Replace($tcText, $winrtLinkerPattern, "`$1$uwpLinkerFlags")
        $modified = $true
    }

    if ($modified) {
        [System.IO.File]::WriteAllText($msvcToolchain, $tcText, [System.Text.UTF8Encoding]::new($false))
        Write-Host "[Patched] $msvcToolchain -> configured UWP /ZW -MD & WindowsApp.lib Xbox linker"
    }
}

# 8. Patch HXCPP msvc-winrt64-setup.bat so VS2022 always resolves platform.winmd and Windows.winmd
$winrtSetupBat = Join-Path $hxcppRoot "toolchain\msvc-winrt64-setup.bat"
if (Test-Path $winrtSetupBat) {
    $batText = [System.IO.File]::ReadAllText($winrtSetupBat)
    if (-not $batText.Contains("UnionMetadata")) {
        $oldLibPath = '@set "LIBPATH=%VCTOOLSINSTALLDIR%lib\x86\store\references;!LIBPATH!"'
        $newLibPath = '@set "LIBPATH=%VCTOOLSINSTALLDIR%lib\x64\store\references;%VCTOOLSINSTALLDIR%lib\x86\store\references;%WindowsSdkDir%UnionMetadata\%WindowsSDKVersion%;%WindowsSdkDir%UnionMetadata;!LIBPATH!"'
        if ($batText.Contains($oldLibPath)) {
            $batText = $batText.Replace($oldLibPath, $newLibPath)
            [System.IO.File]::WriteAllText($winrtSetupBat, $batText, [System.Text.UTF8Encoding]::new($false))
            Write-Host "[Patched] $winrtSetupBat -> added x64 store references & UnionMetadata to LIBPATH"
        }
    }
}

Write-Host "UWP / Xbox Series toolchain patching complete!"

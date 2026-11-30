# FNF: Psych Engine 1.0.4 — UWP Edition (Xbox Series X|S & Windows 10/11)

Versión portada de **Psych Engine 1.0.4** a **Universal Windows Platform (UWP x64)** enfocada en ser directamente jugable en **Xbox Series X|S (Modo Desarrollador / Dev Mode)** y Windows 10/11 UWP.

---

## Características de esta versión UWP (Xbox Series)

- **Compilación nativa C++ UWP (`WinRT64` + AppContainer)**: Usa `hxcpp` con `/ZW /MD -APPCONTAINER`, `WindowsApp.lib`, `xinputuap.lib`, audio de baja latencia mediante **MojoAL + WASAPI WinRT**, y gráficos acelerados por hardware DirectX 11 mediante **Microsoft ANGLE (`libEGL.dll` / `libGLESv2.dll`)**.
- **Optimizado para Xbox Series X|S**:
  - Resolución completa 1080p/4K sin escalado forzado del 200% ni bordes de overscan (`TrySetDisableLayoutScaling(true)` y `UseCoreWindow`).
  - Prevención de cierre accidental al presionar el botón **B** del mando de Xbox (`SDL_WINRT_HANDLE_BACK_BUTTON=1`).
  - Controles de mando Xbox preconfigurados de fábrica y accesos rápidos en menús (`X` para escuchar canción en Freeplay, `Y` para Gameplay Changers, `LB/RB` para desplazamiento rápido, `View` para reiniciar puntuación).
  - Juego base completo incluido (*Tutorial*, *Weeks 1–7* y *Weekend 1*).
- **Módulos incompatibles con UWP retirados / desactivados**:
  - Eliminada la interfaz táctil móvil en pantalla, JNI de Android y opciones exclusivas de móvil.
  - Desactivados `linc_luajit` (JIT bloqueado por hipervisor en Xbox UWP), `hxvlc` (DLLs Win32 de escritorio), `hxdiscord_rpc` (pipes Win32) y escritura en carpeta de instalación de solo lectura (los guardados y logs usan `ApplicationData.Current.LocalFolder`).
- **Credenciales de firma incluidas**: Certificados listos en [`certs/`](certs/CREDENTIALS.md).

---

## Credenciales de Firma UWP Incluidas

| Parámetro | Valor |
| :--- | :--- |
| **Package Identity** | `ShadowMario.PsychEngineUWP` |
| **Publisher** | `CN=PsychEngineUWP` |
| **Certificado PFX** | `certs/PsychEngineUWP_Key.pfx` |
| **Certificado Público CER** | `certs/PsychEngineUWP_Key.cer` |
| **Contraseña PFX** | `psychengine` |

---

## Instalación en Xbox Series X|S (Dev Mode)

1. Descarga de **Releases** (o de **Actions -> Artifacts**):
   - `FNF-PsychEngine-UWP_1.0.4.0_x64.appx`
   - `Microsoft.VCLibs.x64.14.00.appx`
2. Activa **Xbox Dev Mode** en tu consola y abre **Xbox Device Portal** desde tu PC/navegador (`https://<IP-DE-TU-XBOX>:11443`).
3. En **My games & apps**, haz clic en **Add**, sube `FNF-PsychEngine-UWP_1.0.4.0_x64.appx`, haz clic en **Next** y añade la dependencia `Microsoft.VCLibs.x64.14.00.appx`.
4. Una vez instalado, abre el menú (`...`) del juego en el Device Portal -> **View details** y cambia **App type** de `App` a **`Game`** para habilitar toda la potencia de CPU/GPU de Xbox Series X|S.

---

## Controles Predeterminados en Xbox Series X|S

| Acción | Botones en Mando Xbox |
| :--- | :--- |
| **Notas (Izquierda / Abajo / Arriba / Derecha)** | `D-Pad` o `X / A / Y / B` *(personalizable en Options -> Controls)* |
| **Aceptar / Confirmar** | `A` o `Menu (Start)` |
| **Atrás / Cancelar** | `B` |
| **Pausa** | `Menu (Start)` |
| **Escuchar canción (Freeplay)** | `X` |
| **Gameplay Changers (Story / Freeplay)** | `Y` (Freeplay) / `X` (Story Mode) |
| **Reiniciar Score** | `View (Back)` |
| **Scroll rápido en Freeplay** | Mantener `LB` o `RB` |

---

## Compilación desde Código Fuente (Windows)

Requisitos: **Haxe 4.3.6**, **Visual Studio 2022** con carga de trabajo *Desarrollo de la Plataforma universal de Windows (C++ UWP tools)* y **Windows 10/11 SDK**.

```bat
:: 1. Instalar librerías y aplicar parches UWP/Xbox
call setup\windows-uwp.bat

:: 2. Compilar librería estática nativa WinRT64 de Lime (primera vez)
haxelib run lime rebuild windows -winrt -static -64 -release

:: 3. Compilar Psych Engine UWP
haxelib run lime build windows -winrt -static -64 -release -D winrt

:: 4. Empaquetar y firmar el .appx para Xbox Series
powershell -NoProfile -ExecutionPolicy Bypass -File setup\package-uwp.ps1
```

El paquete firmado quedará en `export\uwp-xbox\FNF-PsychEngine-UWP_1.0.4.0_x64.appx`.

---

## Créditos

* **Shadow Mario** & **Riveren** — Psych Engine.
* **Funkin' Crew** (`ninjamuffin99`, `PhantomArcade`, `kawaisprite`, `evilsk8r`) — Friday Night Funkin'.
* Basado en el código previo de Psych Engine 1.0.4 Mobile y adaptado a UWP / Xbox Series X|S.

# Credenciales de Firma UWP / Xbox Series (Dev Mode)

Este directorio incluye las credenciales y certificados preconfigurados para firmar el paquete `.appx` / `.msix` de **FNF: Psych Engine UWP** tanto localmente como en GitHub Actions.

## Datos del Paquete y Certificado

| Campo | Valor |
| :--- | :--- |
| **Package Identity Name** | `ShadowMario.PsychEngineUWP` |
| **Publisher (Subject)** | `CN=PsychEngineUWP` |
| **Publisher Display Name** | `PsychEngineUWP` |
| **Archivo PFX (Clave Privada)** | `certs/PsychEngineUWP_Key.pfx` |
| **Archivo CER (Clave Pública)** | `certs/PsychEngineUWP_Key.cer` |
| **Contraseña del PFX (`Password`)** | `psychengine` |

## Uso en Xbox Series X|S (Modo Desarrollador / Dev Mode)

1. Abre **Xbox Device Portal** desde tu navegador (`https://<IP-DE-TU-XBOX>:11443`).
2. En **Games & apps (My games & apps)** haz clic en **Add**.
3. Selecciona el archivo compilado `FNF-PsychEngine-UWP_1.0.4.0_x64.appx`.
4. En el paso de dependencias (**Dependencies**), agrega `Microsoft.VCLibs.x64.14.00.appx` (incluido junto al artefacto de compilación) si aún no lo tienes instalado en tu consola.
5. Una vez instalado, en el menú de opciones (`...`) de la app dentro del Device Portal, cámbiala de **App** a **Game** en *View details* para habilitar todos los recursos de modo juego en Xbox Series X|S.

## Uso en Windows 10 / 11 (PC UWP)

Ejecuta PowerShell como Administrador y corre:
```powershell
.\certs\Install-Certificate.ps1
```
Luego haz doble clic sobre `FNF-PsychEngine-UWP_1.0.4.0_x64.appx` para instalarlo.

## Regenerar Credenciales (Opcional)

Si deseas generar un nuevo par `.pfx` / `.cer`:
```powershell
.\certs\Generate-Certificate.ps1
```

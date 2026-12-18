# Builds everything with the C# compiler that ships inside Windows.
# No SDK, no NuGet, no downloads.
#
#   .\build.ps1

$ErrorActionPreference = 'Stop'

$root   = $PSScriptRoot
$csc    = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$plugin = Join-Path $root 'plugin\com.knupwns.audioknob.sdPlugin'
$bin    = Join-Path $root 'bin'

if (-not (Test-Path $csc)) { throw "csc.exe not found at $csc" }
New-Item -ItemType Directory -Force $bin | Out-Null
New-Item -ItemType Directory -Force (Join-Path $plugin 'images') | Out-Null

function Invoke-Csc {
    param(
        [string]   $Out,
        [string[]] $Sources,
        [string]   $Target   = 'exe',
        [string[]] $Refs     = @(),
        [string]   $Platform = 'x64'
    )

    $arguments = @('/nologo', "/target:$Target", "/platform:$Platform", '/optimize+', "/out:$Out")
    foreach ($r in $Refs) { $arguments += "/reference:$r" }
    foreach ($s in $Sources) { $arguments += (Join-Path $root $s) }

    & $csc @arguments
    if ($LASTEXITCODE -ne 0) { throw "compilation of $Out failed ($LASTEXITCODE)" }
    Write-Output "  built $(Split-Path $Out -Leaf)"
}

Write-Output 'compiling:'

# The media session API is WinRT. There is no SDK here, so the type metadata is
# taken from the copy Windows itself ships; System.Runtime.dll has to come along
# or the winmd cannot resolve System.Attribute and nothing compiles.
$winmd = 'C:\Windows\System32\WinMetadata'
foreach ($n in 'Windows.Foundation', 'Windows.Media', 'Windows.Storage', 'Windows.ApplicationModel') {
    if (-not (Test-Path (Join-Path $winmd "$n.winmd"))) { throw "missing $n.winmd in $winmd" }
}
# UI Automation (para Serein) vive con WPF, fuera de la carpeta base del framework.
$wpf = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\WPF'
$uia = @((Join-Path $wpf 'UIAutomationClient.dll'), (Join-Path $wpf 'UIAutomationTypes.dll'), (Join-Path $wpf 'WindowsBase.dll'))

$winrt = @(
    (Join-Path $winmd 'Windows.Foundation.winmd')
    (Join-Path $winmd 'Windows.Media.winmd')
    (Join-Path $winmd 'Windows.Storage.winmd')
    (Join-Path $winmd 'Windows.ApplicationModel.winmd')
    'System.Runtime.dll'
)

# Plugin backend: one process serves every action in the manifest.
Invoke-Csc -Out (Join-Path $plugin 'DeckTools.exe') -Target 'winexe' `
           -Sources @('src\AudioCore.cs', 'src\AudioSessions.cs', 'src\Monitors.cs', 'src\Metrics.cs',
                      'src\Shortcuts.cs', 'src\Network.cs', 'src\Labels.cs', 'src\KeyImage.cs',
                      'src\Media.cs', 'src\Json.cs', 'src\PluginHost.cs', 'src\ActionsAudio.cs', 'src\ActionsSystem.cs',
                      'src\ActionsLauncher.cs', 'src\ActionsNetwork.cs', 'src\ActionsSsh.cs',
                      'src\ActionsRemote.cs', 'src\ActionsRustDesk.cs',
                      'src\ActionsSeparator.cs', 'src\ActionsMedia.cs', 'src\ActionsStartDay.cs',
                      'src\DiscordRpc.cs', 'src\DiscordAuth.cs', 'src\DiscordService.cs', 'src\SereinUia.cs',
                      'src\ActionsDiscord.cs', 'src\Wiz.cs', 'src\Tuya.cs',
                      'src\IotConfig.cs', 'src\IotHub.cs', 'src\ActionsIot.cs', 'src\TuyaCloud.cs') `
           -Refs (@('System.Web.Extensions.dll', 'System.Drawing.dll', 'System.Security.dll') + $winrt + $uia)

# Blackout overlay, started by the plugin as a separate process because it needs
# its own message loop.
Invoke-Csc -Out (Join-Path $plugin 'Blackout.exe') -Target 'winexe' `
           -Sources @('tools\Blackout.cs') `
           -Refs @('System.Windows.Forms.dll', 'System.Drawing.dll')

# Command-line companion, handy for checking the audio backend on its own.
Invoke-Csc -Out (Join-Path $bin 'AudioToggle.exe') -Target 'winexe' `
           -Sources @('src\AudioCore.cs', 'src\AudioSessions.cs', 'src\Labels.cs', 'src\AudioToggle.cs')

# Harness that emulates the host software.
Invoke-Csc -Out (Join-Path $bin 'FakeApp.exe') `
           -Sources @('src\AudioCore.cs', 'src\AudioSessions.cs', 'src\Monitors.cs',
                      'src\Labels.cs', 'test\FakeApp.cs')

# Tests offline. No necesitan Discord ni el deck.
Invoke-Csc -Out (Join-Path $bin 'DiscordTests.exe') `
           -Sources @('src\AudioCore.cs', 'src\Json.cs', 'src\DiscordRpc.cs',
                      'src\DiscordAuth.cs', 'test\Assert.cs', 'test\DiscordTests.cs') `
           -Refs @('System.Web.Extensions.dll', 'System.Security.dll')

# Tests IoT offline; no acceden a equipos salvo con --live explícito.
# Comparten el backend para probar también las acciones reales y sus vistas previas.
Copy-Item (Join-Path $plugin 'DeckTools.exe') (Join-Path $bin 'DeckTools.exe') -Force
Invoke-Csc -Out (Join-Path $bin 'IotTests.exe') `
           -Sources @('test\Assert.cs', 'test\IotTests.cs') `
           -Refs @('System.Web.Extensions.dll', 'System.Drawing.dll', (Join-Path $bin 'DeckTools.exe'))

# Companion de consola para el backend de Discord.
Invoke-Csc -Out (Join-Path $bin 'DiscordProbe.exe') `
           -Sources @('src\AudioCore.cs', 'src\Json.cs', 'src\DiscordRpc.cs',
                      'src\DiscordAuth.cs', 'src\DiscordService.cs', 'src\SereinUia.cs', 'tools\DiscordProbe.cs') `
           -Refs (@('System.Web.Extensions.dll', 'System.Security.dll') + $uia)

# Playnite extension for bidirectional D:\Juegos <-> Playnite Installed sync.
$playniteSdk = Join-Path $env:LOCALAPPDATA 'Playnite\Playnite.SDK.dll'
if (Test-Path $playniteSdk) {
    $playniteOut = Join-Path $root 'playnite\DeckToolsSync'
    New-Item -ItemType Directory -Force $playniteOut | Out-Null
    # Only when the source changed: csc is not deterministic, so a needless
    # rebuild yields a "new" DLL and the installer restarts Playnite for it.
    $playniteDll = Join-Path $playniteOut 'DeckToolsPlaynite.dll'
    $playniteSrcFile = Join-Path $root 'src\PlayniteSync.cs'
    if (-not (Test-Path $playniteDll) -or
        (Get-Item $playniteSrcFile).LastWriteTimeUtc -gt (Get-Item $playniteDll).LastWriteTimeUtc) {
        Invoke-Csc -Out $playniteDll -Target 'library' -Platform 'anycpu' `
                   -Sources @('src\PlayniteSync.cs') `
                   -Refs @($playniteSdk, 'System.Drawing.dll')
    }
    Copy-Item (Join-Path $root 'playnite\extension.yaml') (Join-Path $playniteOut 'extension.yaml') -Force
}

# Icon generator, then the icons themselves.
$genIcons = Join-Path $bin 'GenIcons.exe'
Invoke-Csc -Out $genIcons -Sources @('tools\GenIcons.cs') -Refs @('System.Drawing.dll')

Write-Output 'generating icons:'
& $genIcons (Join-Path $plugin 'images') `
            (Join-Path $root 'iconpack\com.knupwns.decktools.sdIconPack') `
            (Join-Path $root 'tools')
if ($LASTEXITCODE -ne 0) { throw "icon generation failed ($LASTEXITCODE)" }

# Las acciones offline cargan los mismos íconos que el backend de producción.
$testImages = Join-Path $bin 'images'
New-Item -ItemType Directory -Force $testImages | Out-Null
Copy-Item (Join-Path $plugin 'images\iot-*.png') $testImages -Force

# Left behind by versions before the backend was renamed.
Remove-Item (Join-Path $plugin 'AudioKnob.exe') -Force -ErrorAction SilentlyContinue

Write-Output ''
Write-Output "plugin ready: $plugin"
Write-Output 'next: .\install-plugin.ps1 -Restart'

# Lanzador para la RTX 5080 (rama fix-nvidia-performance).
#   scripts\play-nvidia.ps1 -Exe <ruta de game_scarlett_master.exe>
#
# Diferencias contra scripts\play.ps1:
#   - Parches del renderizador 2, 5, 6 y 7 encendidos (VICTORY_PORT_*). El #1 va apagado: en la RTX 5080
#     la tarjeta leia esos 185 MB por el bus y el cuadro iba mas lento (3.1 contra 4.2 fps).
#   - Release por defecto (diag es mas lento; usalo solo para sacar logs con -Build diag).
#   - VICTORY_CARD_AWAKE apagado (medido mas lento en NVIDIA: 17.4 contra 19.0 fps).
#   - Siempre las rutas rapidas (lo que -Safe quitaba).
#   - Adaptador NVIDIA elegido por defecto.
#
# -NoPorts      sin los parches del renderizador (para comparar, o si algo se rompe)
# -NoPort 5     apaga solo algunos parches (1 CONSTANTS, 2 DESCRIPTORS, 5 CBV, 6 GUARD, 7 JOURNAL); por defecto 1
#               (-NoPort 0 los enciende todos)
# -SeriesS      perfil Series S (menos resolucion interna, mas rapido)
# -Fps 60       deja al titulo pasar de 30 fps (sin esto se queda en su tope de 30)
# -Build diag   build de diagnostico (mas lento, pero el log explica en que se va el cuadro)
# -Sample       muestrea las pilas de los hilos mas ocupados de los 120 a los 180 s (en que funcion se va el tiempo);
#               escribe profile-<fecha>.txt junto al log
# -Timeline     linea de tiempo de 3 cuadros (hilos, esperas y la GPU): timeline-<fecha>.json y .txt junto al log
#               (solo con -Build diag). -TimelineAt 240: a los 240 s (150 por defecto); hay que estar ya en el mundo
# -More         otros switches: -More @{VICTORY_PANEL='1'}
param(
    [Parameter(Mandatory)][string]$Exe,
    [switch]$NoPorts,
    [int[]]$NoPort = @(1),
    [switch]$SeriesS,
    [switch]$RayTracing,
    [ValidateRange(0, 240)][int]$Fps = 0,
    [ValidateSet('diag', 'release')][string]$Build = 'release',
    [switch]$Sample,
    [switch]$Timeline,
    [ValidateRange(10, 3600)][int]$TimelineAt = 150,
    [hashtable]$More = @{}
)
$settings = @{
    # Maquinaria de envios y copias (igual que play.ps1, sin -Safe)
    VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_RELAY = '2'; VICTORY_WIDE_BACK = '1'; VICTORY_CARD_REHASH_RUNS = '1'
    VICTORY_JOIN_COPIES = '1'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_RELAY_COPY = '1'; VICTORY_CARD_STEPS = '2'
    VICTORY_INDIRECT_BATCH = '2'; VICTORY_MAP_THREADS = '1'; VICTORY_TITLE_PRIORITIES = '0'
    VICTORY_SHOW_AFTER = '1'; VICTORY_AMBIENT = '0.8'; VICTORY_D3D12_DRED = 'light'
    # Copia en la tarjeta de todo búfer del juego (64 KB o más): los chicos son
    # los que los shaders leen miles de veces por cuadro. Replay: 62 -> 26 ms de GPU.
    VICTORY_CARD_BUFFERS_MIN_KB = '64'
    VICTORY_THIN = '1'; VICTORY_JOIN_PARTS = '8'; VICTORY_UPLOAD_AHEAD = '1'
    # Pipelines: 12 hilos a prioridad normal, se anotan para `victory warm`
    VICTORY_PIPELINE_BOOK = '1'; VICTORY_PIPELINE_LOWEST = '0'; VICTORY_PIPELINE_WORKERS = '12'; VICTORY_PIPELINE_SLOW = '0'
    VICTORY_D3D12_ADAPTER = 'NVIDIA'
    # Log sin las lineas repetidas de cada cuadro (texturas re-subidas, primer uso de pipelines, vistas de
    # profundidad): escribirlas a stderr costaba 5-7 % del hilo de envio. Las lineas de estadisticas siguen.
    VICTORY_LOG = 'info,victory_gpu::draw=error,victory_gpu::pipeline=warn,victory_gpu::pipeline::host=warn,victory_gpu::descriptor::host=warn,victory_gpu::port_descriptors=error'
}
# (Pares numero/switch en una lista: con [ordered]@{} un indice entero se lee como posicion, no como llave,
# y solo se encendian el 2 y el 5.)
$ports = @(@(1, 'VICTORY_PORT_CONSTANTS'), @(2, 'VICTORY_PORT_DESCRIPTORS'), @(5, 'VICTORY_PORT_CBV'), @(6, 'VICTORY_PORT_GUARD'), @(7, 'VICTORY_PORT_JOURNAL'))
if (-not $NoPorts) {
    foreach ($p in $ports) { if ($p[0] -notin $NoPort) { $settings[$p[1]] = '1' } }
}
$on = @($ports | Where-Object { $settings[$_[1]] -eq '1' } | ForEach-Object { $_[0] })
Write-Host ("Parches encendidos: " + $(if ($on) { $on -join ', ' } else { 'ninguno' }))
if ($RayTracing) { $settings.VICTORY_BVH_BUILDER = '1' }
if ($Fps -gt 0) {
    $settings.VICTORY_FRAME_INTERVAL_MS = ([math]::Round(1000 / $Fps, 3)).ToString([Globalization.CultureInfo]::InvariantCulture)
}
$logs = Join-Path $env:LOCALAPPDATA 'victory\logs'; New-Item -ItemType Directory -Force $logs | Out-Null
$stamp = '{0:yyyyMMdd-HHmmss}' -f (Get-Date)
if ($Timeline) { $settings.VICTORY_TIMELINE = "$TimelineAt,3,$(Join-Path $logs "timeline-$stamp.json")" }
if ($Sample) { $settings.VICTORY_PROFILE = "120,180,5,$(Join-Path $logs "profile-$stamp.txt")" }
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }

$victory = Join-Path $PSScriptRoot "..\target\$Build\victory.exe"
if (-not (Test-Path $victory)) {
    $how = if ($Build -eq 'diag') { 'cargo build --locked --profile diag -p victory --features diagnostics' } else { 'cargo build --release --locked -p victory' }
    Write-Host "No existe $victory. Compilalo primero: $how"; exit 1
}
if (-not (Test-Path $Exe)) { Write-Host "No existe $Exe."; exit 1 }
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR', 'VICTORY_FIDELITYFX_DIR'
Get-ChildItem Env:VICTORY_* -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }

$log = Join-Path $logs "victory-nvidia-$stamp.log"
$writer = [IO.StreamWriter]::new($log, $false, [Text.UTF8Encoding]::new($false)); $writer.AutoFlush = $true
$writer.WriteLine("# build=$Build switches: " + (($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '))
Write-Host "Log: $log"

$Exe = (Resolve-Path $Exe).Path
$console = if ($SeriesS) { 'series-s' } else { 'series-x' }
Push-Location (Join-Path $PSScriptRoot '..')   # victory.toml se busca aqui
# Todo va al log; a la ventana solo errores y los avisos de la capa (pintar cada linea en la consola es lento).
try { & $victory run $Exe --execute --console $console 2>&1 | ForEach-Object { $line = "$_"; $writer.WriteLine($line); if ($line -match 'ERROR|panicked|^VIctory:') { $line } } }
finally { Pop-Location; $writer.Dispose() }
exit $LASTEXITCODE

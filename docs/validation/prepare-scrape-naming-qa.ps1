param([string]$Destination)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$bundle = Join-Path $repo 'build/windows/x64/runner/Release'
if (-not (Test-Path -LiteralPath (Join-Path $bundle 'hgame_manager.exe') -PathType Leaf)) {
    throw '请先运行 flutter build windows --release。'
}
if (-not $Destination) { $Destination = Join-Path $repo 'build/review-naming-ui-20261126/manual' }
$root = [IO.Path]::GetFullPath($Destination)
if (Test-Path -LiteralPath $root) { throw "验收目录已存在；要重新开始请指定新的 -Destination：$root" }
if ($root.StartsWith(([IO.Path]::GetFullPath($bundle) + '\'), [StringComparison]::OrdinalIgnoreCase)) {
    throw '验收目录必须位于程序构建目录之外。'
}

$app = Join-Path $root 'app'
$data = Join-Path $app 'hgame_manager_data'
$library = Join-Path $root 'Library'
$null = New-Item -ItemType Directory -Path $data, (Join-Path $root 'Outside'), (Join-Path $root 'Imports/C'), (Join-Path $root 'Imports/D') -Force
foreach ($item in Get-ChildItem -LiteralPath $bundle) {
    if ($item.Name -in @('hgame_manager.exe', 'data', 'native_assets.json') -or $item.Extension -eq '.dll') {
        Copy-Item -LiteralPath $item.FullName -Destination $app -Recurse
    }
}
$utf8 = [Text.UTF8Encoding]::new($false)
function Write-JsonFile($Place, $Value) {
    [IO.File]::WriteAllText($Place, (ConvertTo-Json -InputObject $Value -Depth 5), $utf8)
}
Write-JsonFile (Join-Path $data '.app_data_migration_v1.json') @{version=1}
Write-JsonFile (Join-Path $data 'settings.json') @{
    library_path = ConvertTo-Json -InputObject @($library) -Compress
    rename_rules = ConvertTo-Json -InputObject @(@{id='title'; name='游戏标题'; enabled=$true; order=0}) -Compress
    auto_update_enabled = $false
    guide_window_hotkeys_enabled = $false
    keep_played_in_games = $true
    scrape_review_enabled = $true
}
foreach ($name in 'Game', 'Game-extra') {
    $folder = Join-Path $library $name
    $metadata = Join-Path $folder 'HGMDatas'
    $images = Join-Path $metadata 'images'
    $null = New-Item -ItemType Directory -Path $images, (Join-Path $folder 'saves') -Force
    $cover = Join-Path $images 'manual_1.png'
    Copy-Item -LiteralPath (Join-Path $repo 'app_icon.png') -Destination $cover
    $external = Join-Path $library 'Game-extra/HGMDatas/images/manual_1.png'
    Write-JsonFile (Join-Path $metadata 'metadata.json') @{title=$name; intro="本地图片：[图片:$cover]`n相邻目录图片：[图片:$external]"; tags=@('验收')}
    if ($name -eq 'Game') {
        Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32/winver.exe') -Destination $folder
        Copy-Item -LiteralPath $cover -Destination (Join-Path $images 'scrape_99.png')
        [IO.File]::WriteAllText((Join-Path $metadata 'source_url.txt'), 'https://store.steampowered.com/app/620/', $utf8)
    } else {
        [IO.File]::WriteAllText((Join-Path $folder 'keep.txt'), '冲突测试标记', $utf8)
    }
}
Write-Output "验收程序：$(Join-Path $app 'hgame_manager.exe')"
Write-Output "样例游戏库：$library"

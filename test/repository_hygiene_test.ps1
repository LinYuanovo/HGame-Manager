$ErrorActionPreference = 'Stop'
$checker = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools/check_repository_hygiene.ps1'
$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testRoot = Join-Path $temporaryRoot ('hgm-hygiene-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
$pwsh = (Get-Process -Id $PID).Path
$checks = 0

function Check-Result([int]$Expected, [string]$Reason) {
    $output = & $pwsh -NoProfile -File $checker -RepositoryRoot $testRoot 2>&1
    if ($LASTEXITCODE -ne $Expected) { throw "仓库检查结果不符：$Reason" }
    if (($output -join "`n").Contains(('x' * 100))) { throw '检查输出回显了认证值' }
    $script:checks++
}

try {
    & git init --quiet $testRoot
    if ($LASTEXITCODE -ne 0) { throw '无法创建隔离 Git 测试仓库' }
    New-Item -ItemType Directory -Path (Join-Path $testRoot 'test/fixtures') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $testRoot 'lib') | Out-Null
    Set-Content -LiteralPath (Join-Path $testRoot '.gitignore') -Value @('build/', '*.zip')
    Set-Content -LiteralPath (Join-Path $testRoot 'test/fixtures/page.json') -Value '{"title":"示例"}'
    Set-Content -LiteralPath (Join-Path $testRoot 'lib/example.dart') -Value "const cookie = 'fake-cookie';"
    Check-Result 0 '匿名样本与短假值应可提交'

    New-Item -ItemType Directory -Path (Join-Path $testRoot 'build') | Out-Null
    Set-Content -LiteralPath (Join-Path $testRoot 'build/result.log') -Value '本地输出'
    Check-Result 0 '忽略目录中的产物不应阻断'

    Set-Content -LiteralPath (Join-Path $testRoot 'test/fixtures/sample.png') -Value '匿名 fixture'
    Check-Result 0 'fixtures 中的匿名资源应允许'
    Remove-Item -LiteralPath (Join-Path $testRoot 'test/fixtures/sample.png')

    $artifact = Join-Path $testRoot 'test/result.txt'
    Set-Content -LiteralPath $artifact -Value '生成内容'
    Check-Result 1 '新增结果文件应阻断'
    Remove-Item -LiteralPath $artifact

    $screenshot = Join-Path $testRoot 'test/nested/screenshot.png'
    New-Item -ItemType Directory -Path (Split-Path -Parent $screenshot) | Out-Null
    Set-Content -LiteralPath $screenshot -Value '生成截图'
    Check-Result 1 '非 fixtures 目录中的嵌套截图应阻断'
    Remove-Item -LiteralPath $screenshot

    $csv = Join-Path $testRoot 'test/nested/result.csv'
    Set-Content -LiteralPath $csv -Value '生成结果'
    Check-Result 1 '非 fixtures 目录中的 CSV 结果应阻断'
    Remove-Item -LiteralPath $csv

    $archive = Join-Path $testRoot 'test/nested/output.zip'
    Set-Content -LiteralPath $archive -Value '生成归档'
    & git -C $testRoot add --force -- test/nested/output.zip
    if ($LASTEXITCODE -ne 0) { throw '无法暂存隔离归档样本' }
    Check-Result 1 '已暂存的忽略 ZIP 产物仍应阻断'
    & git -C $testRoot rm --cached -- test/nested/output.zip
    if ($LASTEXITCODE -ne 0) { throw '无法清理隔离归档索引样本' }
    Remove-Item -LiteralPath $archive

    $sensitive = Join-Path $testRoot 'lib/credential.dart'
    Set-Content -LiteralPath $sensitive -Value ("const cookie = '" + ('x' * 100) + "';")
    Check-Result 1 '长认证字面量应阻断且脱敏'
    Set-Content -LiteralPath $sensitive -Value ("const header = 'sample_auth=" + ('x' * 100) + "';")
    Check-Result 1 '任意变量名中的会话 Cookie 应阻断'
    & git -C $testRoot add -- lib/credential.dart
    if ($LASTEXITCODE -ne 0) { throw '无法暂存隔离认证样本' }
    Set-Content -LiteralPath $sensitive -Value "const header = 'fake';"
    Check-Result 1 '只清理工作树时仍须阻断暂存区中的旧值'
    & git -C $testRoot add -- lib/credential.dart
    Check-Result 0 '暂存区更新为假值后应通过'
    Remove-Item -LiteralPath $sensitive

    & git -C $testRoot add -- lib/example.dart
    if ($LASTEXITCODE -ne 0) { throw '无法暂存隔离样本' }
    Remove-Item -LiteralPath (Join-Path $testRoot 'lib/example.dart')
    Check-Result 0 '工作树已删除的旧索引文件应跳过'
    Write-Output "仓库检查专项通过：$checks 项。"
} finally {
    $resolved = [IO.Path]::GetFullPath($testRoot)
    if (-not $resolved.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetFileName($resolved) -notlike 'hgm-hygiene-*') {
        throw '拒绝清理隔离测试根目录之外的路径'
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}

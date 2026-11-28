param([string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$paths = @(& git -C $root -c core.quotepath=false ls-files --cached --others --exclude-standard)
if ($LASTEXITCODE -ne 0) { throw '无法读取 Git 文件清单' }
$staged = @(& git -C $root -c core.quotepath=false diff --cached --no-renames --name-only --diff-filter=AMT)
if ($LASTEXITCODE -ne 0) { throw '无法读取暂存区差异' }

# 只输出路径、行号和问题类型；不回显命中的源文本或认证值。
$forbidden = '^(kubai-tasks/|docs/(work|reviews|validation|design|superpowers)/)|^docs/development/.*(?:-plan|-handoff|-parity)\.md$|^test/(?!fixtures/)(?!README\.md$).+\.(db|sqlite|txt|json|md|csv|png|jpe?g|webp|gif|bmp|tiff?|avif|heic|zip|7z|rar|tar|gz|bz2|xz|pdf|log|tmp)$|(^|/)(settings|app_settings)\.json$|(^|/)\.env(?:\.local|\..*\.local)?$|\.(log|tmp|db-shm|db-wal|pfx|p12)$'
$literal = [regex]::new('(?is)\b(?:cookie|token|api_?key|password|authorization)\s*=\s*([''"])(?<value>[^''"\r\n]*)\1')
$sessionCookie = [regex]::new('(?i)(?:\w*auth|SESSDATA|bili_jct|sessionid)=[A-Za-z0-9%+/_=.-]{24,}')
$privateKey = [regex]::new('-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----')
$findings = [Collections.Generic.List[string]]::new()

function Test-Candidate([string]$relative, [bool]$fromIndex) {
    $full = Join-Path $root $relative
    if (-not $fromIndex -and -not (Test-Path -LiteralPath $full -PathType Leaf)) { return }
    if ($relative -match $forbidden) {
        $findings.Add("${relative}: 应存放于本地输出或工作资料目录")
    }
    if ([IO.Path]::GetExtension($relative) -notin @('.dart', '.py', '.ps1', '.json', '.yaml', '.yml', '.md', '.txt', '.html', '.htm', '.pem', '.key')) { return }
    if ($fromIndex) {
        $text = (& git -C $root cat-file blob ":$relative") -join "`n"
        if ($LASTEXITCODE -ne 0) { throw '无法读取暂存文件内容' }
    } else {
        if ((Get-Item -LiteralPath $full -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
        $text = [IO.File]::ReadAllText($full)
    }
    foreach ($match in $literal.Matches($text)) {
        $value = $match.Groups['value'].Value
        # 短假值、环境读取及字段访问不会匹配长认证字面量。
        if ($value.Length -lt 80) { continue }
        $line = 1 + [regex]::Matches($text.Substring(0, $match.Index), "`n").Count
        $findings.Add("${relative}:${line}: 长认证字面量，请使用本地配置或环境")
    }
    foreach ($match in $sessionCookie.Matches($text)) {
        $line = 1 + [regex]::Matches($text.Substring(0, $match.Index), "`n").Count
        $findings.Add("${relative}:${line}: 疑似会话 Cookie，请核验并脱敏")
    }
    # 本地 TLS 测试证书由测试代码生成；仓库不收录私钥。
    if ($privateKey.IsMatch($text)) {
        $findings.Add("${relative}: 私钥内容应由测试生成或从本地读取")
    }
}

foreach ($relative in ($paths | Sort-Object -Unique)) { Test-Candidate $relative $false }
foreach ($relative in $staged) { Test-Candidate $relative $true }

if ($findings.Count -gt 0) {
    $findings | Sort-Object -Unique | Write-Output
    Write-Output ('仓库检查失败，候选问题数：' + $findings.Count)
    exit 1
}
Write-Output ('仓库检查通过，已检查 Git 路径候选：' + $paths.Count)

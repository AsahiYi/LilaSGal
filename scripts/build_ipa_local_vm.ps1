<#
.SYNOPSIS
    通过 SSH 联动本地 E:\Data\reims-go macOS 虚拟机编译 LilaSGal unsigned IPA。
.NOTES
    编码：UTF-8 with BOM（适配 Windows PowerShell 5.1）。
    本地临时包使用项目 out 目录，结束后自动清理。
#>
param(
    [ValidateSet('device', 'simulator')]
    [string]$Mode = 'device',
    [string]$SshHost = '127.0.0.1',
    [int]$SshPort = 33133,
    [string]$SshUser = 'asahi',
    [string]$SshKey = 'C:\Users\伊\.ssh\reims_vm',
    # [Codex 2026-12-13] 每次在构建盘新建独立目录，保留已有工作树。
    # [string]$RemoteDir = '~/LilaSGal'
    [string]$RemoteDir = '/Volumes/Build/AriaS-local'
    # [Muse 2026-12-11] 原文：[string]$RemoteDir = '~/LilaSGal_build'
    # 原因：手册 docs/PROJECT-MANUAL.md（仓库副本 ~/LilaSGal，L68/132/170-171/220-221）与 docs/QK-REVIEW.md:72 均写 ~/LilaSGal，脚本的 ~/LilaSGal_build 与手册不一致，以手册为准统一
)

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$OutDir = Join-Path $ProjectRoot 'out'
# [Codex 2026-12-14] 原 $TmpRoot = 'D:\deepseekhs\YiyiYi\tmp'，跟随当前工作区。
$TmpRoot = $OutDir
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
# 原 $TmpRoot 单独建目录，现复用已创建的 $OutDir。

$env:TEMP = $TmpRoot
$env:TMP = $TmpRoot

if (-not (Test-Path -LiteralPath $SshKey)) {
    throw "未找到 macOS 虚拟机 SSH 私钥：$SshKey"
}

$tarLocal = Join-Path $TmpRoot ("lilasgal_src_" + [DateTime]::Now.ToString('yyyyMMdd_HHmmss') + ".tar.gz")
$remoteTarget = "${SshUser}@${SshHost}"

try {
    Write-Host "[1/4] 探测本地 macOS VM SSH 连通性 (${remoteTarget}:${SshPort})..." -ForegroundColor Cyan
    & ssh -i $SshKey -p $SshPort -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new $remoteTarget "uname -a && xcodebuild -version"
    if ($LASTEXITCODE -ne 0) {
        throw "无法连接 macOS 虚拟机，请先启动 E:\Data\reims-go 并等待系统进入桌面。"
    }

    Write-Host "[2/4] 打包源码到临时归档（跳过 build/target/out）..." -ForegroundColor Cyan
    Push-Location $ProjectRoot
    try {
        # [Muse 2026-12-11] 原文：& tar --exclude='rust/target' --exclude='ios/build' --exclude='ios/Vendor' --exclude='ios/LilaSGal.xcodeproj' --exclude='out' --exclude='.git' -czf $tarLocal .
        # 原因：排除 ios/Vendor 会使打出的 device IPA 不含引擎 framework，成了无引擎的壳还以成功退出；去掉该排除项，引擎随源码一起传到 VM
        # [Codex 2026-12-13] 只带构建所需目录，避免捎上本地测试资料。
        # & tar --exclude='rust/target' --exclude='ios/build' --exclude='ios/LilaSGal.xcodeproj' --exclude='out' --exclude='.git' -czf $tarLocal .
        & tar --exclude='rust/target' --exclude='ios/build' --exclude='ios/LilaSGal.xcodeproj' -czf $tarLocal ios rust scripts engines
        if ($LASTEXITCODE -ne 0) { throw "tar 打包失败。" }
    } finally {
        Pop-Location
    }

    Write-Host "[3/4] 上传源码并在 macOS VM 执行构建 (mode=$Mode)..." -ForegroundColor Cyan
    # [Codex 2026-12-13] 不再清空远程目录。全新目录才可解包。
    # & ssh -i $SshKey -p $SshPort $remoteTarget "rm -rf $RemoteDir && mkdir -p $RemoteDir"
    if ($RemoteDir -cnotmatch '^/Volumes/Build/[A-Za-z0-9_-]+$') { throw '请使用构建盘上的独立目录前缀。' }
    $RemoteDir += '-' + [Guid]::NewGuid().ToString('N')
    & ssh -i $SshKey -p $SshPort $remoteTarget "mkdir $RemoteDir"
    if ($LASTEXITCODE -ne 0) { throw '创建独立构建目录失败。' }
    & scp -i $SshKey -P $SshPort $tarLocal "${remoteTarget}:${RemoteDir}/src.tar.gz"
    if ($LASTEXITCODE -ne 0) { throw "scp 上传失败。" }

    # [Codex 2026-12-13] 优先随包框架，缺失时只读复用 fixes 的六框架。
    # $remoteCmd = 'set -e; export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; cd ' + $RemoteDir + ' && tar -xzf src.tar.gz && rm -f src.tar.gz && chmod +x scripts/build_rust_ios.sh scripts/build_ipa_macos.sh && ./scripts/build_ipa_macos.sh ' + $Mode
    $frameworks = if ($Mode -eq 'device') { 'Frameworks' } else { 'SimFrameworks' }
    # [Codex 2026-12-14] 旧流程只复用六框架，新增 CMVS 从固定源构建。
    $remoteCmd = 'set -e; export PATH="$HOME/tools/bin:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; cd ' + $RemoteDir +
        '; tar -xzf src.tar.gz; test -f scripts/build_ipa_macos.sh; mkdir -p ios/Vendor/' + $frameworks +
        '; for fw in krkr2 LilaONS siglus_rs ethornell_rs rfvp sena_rs; do rel=ios/Vendor/' + $frameworks +
        '/$fw.framework; if [ ! -d $rel ]; then cp -R ~/LilaSGal-fixes/$rel $rel; fi; test -f $rel/$fw; done; bash scripts/build_cmvs_ios.sh ' + $Mode + '; bash scripts/build_ipa_macos.sh ' + $Mode
    Write-Host "独立构建目录 $RemoteDir"
    & ssh -i $SshKey -p $SshPort $remoteTarget $remoteCmd
    if ($LASTEXITCODE -ne 0) { throw "macOS VM 构建失败，请查看上方日志。" }

    if ($Mode -eq 'device') {
        Write-Host "[4/4] 拉取 unsigned IPA 回本地 $OutDir ..." -ForegroundColor Cyan
        # [Codex 2026-12-13] 旧文件名不再存在。只拉本次版本，逐项检查并核验 SHA-256。
        # & scp -i $SshKey -P $SshPort "${remoteTarget}:${RemoteDir}/out/LilaSGal-unsigned.ipa" $OutDir
        # & scp -i $SshKey -P $SshPort "${remoteTarget}:${RemoteDir}/out/LilaSGal-unsigned.ipa.sha256" $OutDir
        # if ($LASTEXITCODE -ne 0) { throw "拉取 IPA 失败。" }
        # Write-Host "构建完成！产物位于：$(Join-Path $OutDir 'LilaSGal-unsigned.ipa')" -ForegroundColor Green
        $versionLine = Select-String -LiteralPath (Join-Path $ProjectRoot 'ios/project.yml') -Pattern '^\s*MARKETING_VERSION:\s*"([0-9.]+)"'
        if (-not $versionLine) { throw '无法读取版本号。' }
        $ipa = 'AriaS-' + $versionLine.Matches[0].Groups[1].Value + '-unsigned.ipa'
        foreach ($name in @($ipa, "$ipa.sha256")) {
            & scp -i $SshKey -P $SshPort ($remoteTarget + ':' + $RemoteDir + '/out/' + $name) $OutDir
            if ($LASTEXITCODE -ne 0) { throw "拉取 $name 失败。" }
        }
        $expected = ((Get-Content -LiteralPath (Join-Path $OutDir "$ipa.sha256") -Raw) -split '\s+')[0]
        $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $OutDir $ipa)).Hash
        if ($actual -ne $expected) { throw 'IPA 校验失败。' }
        Write-Host "已校验 $ipa SHA-256 $actual" -ForegroundColor Green
    } else {
        Write-Host "[4/4] 模拟器包已构建完成（位于虚拟机 $RemoteDir/ios/build/simulator/）。" -ForegroundColor Green
    }
} finally {
    if (Test-Path -LiteralPath $tarLocal) {
        Remove-Item -LiteralPath $tarLocal -Force -ErrorAction SilentlyContinue
    }
}
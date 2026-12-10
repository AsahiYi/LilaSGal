<#
.SYNOPSIS
    通过 SSH 联动本地 E:\Data\reims-go macOS 虚拟机编译 LilaSGal unsigned IPA。
.NOTES
    编码：UTF-8 with BOM（适配 Windows PowerShell 5.1）。
    禁写 C 盘：所有本地临时包仅使用 D:\deepseekhs\YiyiYi\tmp，结束后自动清理。
#>
param(
    [ValidateSet('device', 'simulator')]
    [string]$Mode = 'device',
    [string]$SshHost = '127.0.0.1',
    [int]$SshPort = 33133,
    [string]$SshUser = 'asahi',
    [string]$SshKey = 'C:\Users\伊\.ssh\reims_vm',
    [string]$RemoteDir = '~/LilaSGal'
    # [Muse 2026-12-11] 原文：[string]$RemoteDir = '~/LilaSGal_build'
    # 原因：手册 docs/PROJECT-MANUAL.md（仓库副本 ~/LilaSGal，L68/132/170-171/220-221）与 docs/QK-REVIEW.md:72 均写 ~/LilaSGal，脚本的 ~/LilaSGal_build 与手册不一致，以手册为准统一
)

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$OutDir = Join-Path $ProjectRoot 'out'
$TmpRoot = 'D:\deepseekhs\YiyiYi\tmp'
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
if (-not (Test-Path -LiteralPath $TmpRoot)) { New-Item -ItemType Directory -Path $TmpRoot | Out-Null }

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
        & tar --exclude='rust/target' --exclude='ios/build' --exclude='ios/LilaSGal.xcodeproj' --exclude='out' --exclude='.git' -czf $tarLocal .
        if ($LASTEXITCODE -ne 0) { throw "tar 打包失败。" }
    } finally {
        Pop-Location
    }

    Write-Host "[3/4] 上传源码并在 macOS VM 执行构建 (mode=$Mode)..." -ForegroundColor Cyan
    & ssh -i $SshKey -p $SshPort $remoteTarget "rm -rf $RemoteDir && mkdir -p $RemoteDir"
    & scp -i $SshKey -P $SshPort $tarLocal "${remoteTarget}:${RemoteDir}/src.tar.gz"
    if ($LASTEXITCODE -ne 0) { throw "scp 上传失败。" }

    $remoteCmd = 'set -e; export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; cd ' + $RemoteDir + ' && tar -xzf src.tar.gz && rm -f src.tar.gz && chmod +x scripts/build_rust_ios.sh scripts/build_ipa_macos.sh && ./scripts/build_ipa_macos.sh ' + $Mode
    & ssh -i $SshKey -p $SshPort $remoteTarget $remoteCmd
    if ($LASTEXITCODE -ne 0) { throw "macOS VM 构建失败，请查看上方日志。" }

    if ($Mode -eq 'device') {
        Write-Host "[4/4] 拉取 unsigned IPA 回本地 $OutDir ..." -ForegroundColor Cyan
        & scp -i $SshKey -P $SshPort "${remoteTarget}:${RemoteDir}/out/LilaSGal-unsigned.ipa" $OutDir
        & scp -i $SshKey -P $SshPort "${remoteTarget}:${RemoteDir}/out/LilaSGal-unsigned.ipa.sha256" $OutDir
        if ($LASTEXITCODE -ne 0) { throw "拉取 IPA 失败。" }
        Write-Host "构建完成！产物位于：$(Join-Path $OutDir 'LilaSGal-unsigned.ipa')" -ForegroundColor Green
    } else {
        Write-Host "[4/4] 模拟器包已构建完成（位于虚拟机 $RemoteDir/ios/build/simulator/）。" -ForegroundColor Green
    }
} finally {
    if (Test-Path -LiteralPath $tarLocal) {
        Remove-Item -LiteralPath $tarLocal -Force -ErrorAction SilentlyContinue
    }
}
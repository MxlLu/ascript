$ErrorActionPreference = "Stop"

Write-Host "[1/3] 安装图形化激活器依赖..." -ForegroundColor Cyan
python -m pip install --upgrade pip
python -m pip install -r "$PSScriptRoot\requirements.txt"

Write-Host "[2/3] 使用 PyInstaller 打包无黑框图形化 Windows 激活器 exe..." -ForegroundColor Cyan
pyinstaller `
    --noconfirm `
    --onefile `
    --windowed `
    --name "ios-agent-active" `
    --paths "$PSScriptRoot" `
    --hidden-import "activate" `
    --collect-all "webview" `
    --collect-all "pymobiledevice3" `
    --collect-all "developer_disk_image" `
    --distpath "$PSScriptRoot\dist" `
    --workpath "$PSScriptRoot\build" `
    --specpath "$PSScriptRoot\build" `
    "$PSScriptRoot\gui.py"

Write-Host "[3/3] 打包完成: $PSScriptRoot\dist\ios-agent-active.exe" -ForegroundColor Green

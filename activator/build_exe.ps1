$ErrorActionPreference = "Stop"

Write-Host "[1/3] 安装激活器依赖..." -ForegroundColor Cyan
python -m pip install --upgrade pip
python -m pip install -r "$PSScriptRoot\requirements.txt"

Write-Host "[2/3] 使用 PyInstaller 打包独立 Windows 激活器 exe..." -ForegroundColor Cyan
pyinstaller `
    --noconfirm `
    --onefile `
    --console `
    --name "ios-agent-active" `
    --collect-all "pymobiledevice3" `
    --collect-all "developer_disk_image" `
    --distpath "$PSScriptRoot\dist" `
    --workpath "$PSScriptRoot\build" `
    --specpath "$PSScriptRoot\build" `
    "$PSScriptRoot\activate.py"

Write-Host "[3/3] 打包完成: $PSScriptRoot\dist\ios-agent-active.exe" -ForegroundColor Green

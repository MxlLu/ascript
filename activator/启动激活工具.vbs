Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
guiPy = scriptDir & "\gui.py"

pythonw = "pythonw.exe"
If fso.FileExists("D:\Python312\pythonw.exe") Then
    pythonw = "D:\Python312\pythonw.exe"
End If

' 0 = 隐藏窗口（完全无黑框），False = 不阻塞
shell.Run """" & pythonw & """ """ & guiPy & """", 0, False

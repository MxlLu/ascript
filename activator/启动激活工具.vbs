Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
guiPy = scriptDir & "\gui.py"

pythonw = "pythonw.exe"
If fso.FileExists("D:\Python312\pythonw.exe") Then
    pythonw = "D:\Python312\pythonw.exe"
End If

shell.CurrentDirectory = scriptDir
shell.Run """" & pythonw & """ """ & guiPy & """", 1, False

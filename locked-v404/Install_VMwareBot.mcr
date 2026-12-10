COMMENT : === Auto-Install VMQueueAgent v3.1.7 (Sementara, otomatis dikembalikan ke script asli) ===
DELAY : 4000
IF FILE EXISTS : Z:\Documents\VMwareBot\1_KLIK_INSTALL_VM.bat
OPEN FILE : C:\Windows\System32\cmd.exe : /c Z:\Documents\VMwareBot\1_KLIK_INSTALL_VM.bat --from-macro : 0
DELAY : 5000
GOTO : DONE_INSTALL
ENDIF
IF FILE EXISTS : \\vmware-host\Shared Folders\Documents\VMwareBot\1_KLIK_INSTALL_VM.bat
OPEN FILE : C:\Windows\System32\cmd.exe : /c "\\vmware-host\Shared Folders\Documents\VMwareBot\1_KLIK_INSTALL_VM.bat" --from-macro : 0
DELAY : 5000
ENDIF
LABEL : DONE_INSTALL

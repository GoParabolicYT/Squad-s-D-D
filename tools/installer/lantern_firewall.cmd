@echo off
rem Adds (or refreshes) the Windows Firewall rule "Lantern" for Lantern.exe in this folder, so friends can
rem join a game this PC hosts. Needs administrator rights: the installer runs it elevated when its firewall
rem task is ticked. Fallback by hand: right-click this file > Run as administrator.
rem   lantern_firewall.cmd          add the rule (an old one with the same name is replaced)
rem   lantern_firewall.cmd remove   remove the rule
netsh advfirewall firewall delete rule name="Lantern" >nul 2>&1
if /i "%~1"=="remove" exit /b 0
netsh advfirewall firewall add rule name="Lantern" dir=in action=allow program="%~dp0Lantern.exe" enable=yes profile=private,public description="Lets friends join a Lantern game this PC hosts."
exit /b %errorlevel%

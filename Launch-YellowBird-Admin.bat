@echo off
title Launching SKH Transit Admin Portal...
if exist "%~dp0SKH-Transit-Admin\SKH Transit Admin Portal.exe" (
    start "" "%~dp0SKH-Transit-Admin\SKH Transit Admin Portal.exe"
) else (
    start "" "%~dp0electron\dist-release\SKH Transit Admin Portal.exe"
)
exit

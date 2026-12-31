# Draws docs/evidence/issue-83-84/fonts.dart with the Windows engine and the fonts of
# Windows, without a window. Run on the Windows test machine; -Dir holds kernel_blob.bin.
param([string]$Dir)
$flutter = Split-Path (Split-Path (Get-Command flutter).Source)
$engine = "$flutter\bin\cache\artifacts\engine\windows-x64"
$env:FMP_FONTS_OUT = $Dir
$p = Start-Process "$engine\flutter_tester.exe" -NoNewWindow -PassThru -RedirectStandardError "$Dir\fonts.err" -ArgumentList "--disable-vm-service --enable-software-rendering --non-interactive --icu-data-file-path=$engine\icudtl.dat --flutter-assets-dir=$Dir $Dir\kernel_blob.bin"
$null = $p.Handle
if (-not $p.WaitForExit(45000)) { Stop-Process -Id $p.Id; 'timeout' }
"exit $($p.ExitCode)"
Get-Content "$Dir\fonts.err" -TotalCount 20

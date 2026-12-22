# Windows GDExtension contract

`win_platform.gdextension` reserves the Windows x86_64 library. The C++ source
uses the real GDExtension build headers at release time and exports the storage
and Credential Manager contract functions without a fake initializer. Atomic
replacement opens the staging file with `GENERIC_WRITE`, checks
`FlushFileBuffers`, uses `MoveFileExW` for first creation and `ReplaceFileW`
for replacement, and returns failure on every unchecked Win32 result.

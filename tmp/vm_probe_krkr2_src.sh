#!/bin/bash
# Locate the krkr2 source tree on the VM and find where debugWindowEnabled is defined and where ExecScript is called
set -u
F=$(find "$HOME" -maxdepth 8 -type f -name SysInitIntf.cpp -path '*cpp/core/base/*' 2>/dev/null | head -3)
echo "CANDIDATES:"; echo "$F"
S=$(echo "$F" | head -1 | sed 's#/cpp/core/base/SysInitIntf.cpp##')
echo "SRC=$S"
[ -n "$S" ] || { echo NO_SRC; exit 1; }
cd "$S" || exit 1
echo '=== debugWindowEnabled ==='
grep -rn --include='*.cpp' --include='*.h' --include='*.tjs' --include='*.ks' 'debugWindowEnabled' . | head -30
echo '=== ExecScript / TVPExecuteScript ==='
grep -rn --include='*.cpp' -E 'TVPExecuteScript|ExecScript\(' cpp | head -30
echo '=== Scripts.exec context ==='
grep -rn --include='*.cpp' -E 'TJS_NATIVE_CLASS_METHOD_DECL\(/\*func\. name\*/exec|context' cpp/core/base/ScriptMgnIntf.cpp | head -30

#!/bin/bash
set -u
cd /Users/asahi/.cache/shinki-krkr2-work/src || exit 1
echo '=== TVPSystemUninitCalled / SystemInit latches ==='
grep -rn --include='*.cpp' --include='*.h' -E 'TVPSystemUninitCalled|TVPSystemInitCalled|TVPSystemInit\(' cpp shinki | head -30
echo '=== SysInitIntf.cpp 1-40 ==='
sed -n '1,40p' cpp/core/base/SysInitIntf.cpp
echo '=== SysInitIntf.cpp 100-180 (atexit list) ==='
sed -n '100,180p' cpp/core/base/SysInitIntf.cpp
echo '=== TVPAddAtExitHandler call sites ==='
grep -rn --include='*.cpp' -E 'TVPAddAtExitHandler|tTVPAtExitHandlerRegister' cpp shinki | head -40
echo '=== TVPScriptEngine AddRef ==='
grep -rn --include='*.cpp' -E 'TVPScriptEngine->AddRef|TVPGetScriptEngine\(\)->AddRef' cpp shinki | head -20
echo '=== static native ClassID ==='
grep -rn --include='*.cpp' --include='*.h' -E 'static +tjs_int32 +ClassID|ClassID *= *-1|TJSRegisterNativeClass' cpp/core/tjs2 | head -20
echo DONE
exit 0

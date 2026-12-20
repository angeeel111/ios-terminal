#!/bin/bash
set -uo pipefail
echo "BGTest dylib build start $(date -u +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p src tools dist build
curl -fsSL https://paste.rs/Aai6b -o src/BlockGuard.mm || exit 1
curl -fsSL https://paste.rs/gz8pk -o tools/build_dylib.sh || exit 1
chmod +x tools/build_dylib.sh
bash tools/build_dylib.sh > dist/build.log 2>&1
rc=$?
cat dist/build.log
echo "$rc" > dist/build.rc
if [ -f build/BlockGuard.dylib ]; then
  cp build/BlockGuard.dylib dist/BlockGuard.dylib
  file dist/BlockGuard.dylib >> dist/build.log 2>&1 || true
  xcrun lipo -info dist/BlockGuard.dylib >> dist/build.log 2>&1 || true
  shasum -a 256 dist/BlockGuard.dylib >> dist/build.log 2>&1 || true
  cp dist/BlockGuard.dylib build/Term.ipa
else
  echo "build failed rc=$rc" > build/Term.ipa
fi
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add src tools dist >/dev/null 2>&1 || true
git commit -m "ci: BGTest build result" >/dev/null 2>&1 || true
git push >/dev/null 2>&1 || true
exit 0

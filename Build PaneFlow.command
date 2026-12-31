#!/bin/bash
# Build locally. No installation, network access, or system preference changes.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH PANEFLOW_TEST_OUTPUT PANEFLOW_TEST_EXTENDED
cd -P -- "$(dirname -- "$0")"
if [[ ! -f build.sh || ! -d Sources || ! -f Info.plist ]]; then
    echo '请完整解压源码，再从 PaneFlow 文件夹运行。 / Extract the entire source archive and run this inside PaneFlow.' >&2
    exit 1
fi
echo "正在本机编译浮光，初次可能需要几分钟。 / Building PaneFlow locally. The first build can take a few minutes."
DEBUG=0 /bin/bash ./build.sh
echo "正在自检… / Running local checks…"
.build/PaneFlow.app/Contents/MacOS/PaneFlow --self-test
echo "编译与自检完成。请将 PaneFlow.app 拖入「应用程序」。"
echo "Build and self-test passed. Drag PaneFlow.app to Applications."
if [[ "${PANEFLOW_NO_REVEAL:-0}" == 1 ]] || ! /usr/bin/open -R "$PWD/.build/PaneFlow.app"; then
    echo "访达 / Finder · ⇧⌘G → $PWD/.build/PaneFlow.app"
fi

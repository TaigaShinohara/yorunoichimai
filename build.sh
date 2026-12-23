#!/bin/bash
# よるの1まい ビルド入口
# .local-build/env.sh があれば読む（ローカルミラーや専用の Gradle ホームを使う環境向け）
set -e
cd "$(dirname "$0")"
if [ -f .local-build/env.sh ]; then source .local-build/env.sh; fi
exec flutter build apk --release "$@"

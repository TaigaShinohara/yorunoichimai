#!/bin/bash
# よるの1まい ビルド入口（依存はローカルミラー経由・Gradleはプロジェクト専用ホーム）
set -e
cd "$(dirname "$0")"
source .local-build/env.sh
exec flutter build apk --release "$@"

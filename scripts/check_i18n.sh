#!/usr/bin/env bash
# assets/i18n の各言語ファイルが、基準言語 (en) と同じキーを持っているか確認する。
# slang analyze は zh と zh_TW が併存すると zh を解析対象から落とすため、jq で直接比較している。
# 複数形 (one/other など) は言語ごとに必要な形が異なるため、比較から除外する。
set -euo pipefail

dir="assets/i18n"
base="$dir/strings_en.i18n.json"

keys() {
  jq -r '
    [paths(scalars)
      | if (.[-1] | tostring | test("^(zero|one|two|few|many|other)$")) then .[:-1] else . end
      | map(tostring) | join(".")]
    | unique | .[]
  ' "$1"
}

base_keys=$(keys "$base")
failed=0

for file in "$dir"/strings_*.i18n.json; do
  [ "$file" = "$base" ] && continue
  locale_keys=$(keys "$file")

  missing=$(comm -23 <(echo "$base_keys") <(echo "$locale_keys"))
  extra=$(comm -13 <(echo "$base_keys") <(echo "$locale_keys"))

  if [ -n "$missing" ] || [ -n "$extra" ]; then
    failed=1
    echo "NG: $file"
    [ -n "$missing" ] && echo "  en にあるが未翻訳:" && echo "$missing" | sed 's/^/    - /'
    [ -n "$extra" ] && echo "  en にない不要なキー:" && echo "$extra" | sed 's/^/    - /'
  fi
done

if [ "$failed" -eq 0 ]; then
  echo "OK: すべての言語ファイルのキーが $base と一致しています"
fi
exit "$failed"

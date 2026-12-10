#!/bin/bash
# link-test.sh: links RenderTest against the whole MPVKit product with every member of every archive
# force-loaded (in three links, see render-test.sh --force-load), and runs it each time (a frame with
# gpu-next and with gpu). This catches what a plain link never pulls in: duplicate symbols inside an
# archive, or a member's missing dependency (v0.43.0-dev.1's Libdovi). Arguments go to render-test.sh
# (--dist <dir>, --package <file>).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
st=0
for g in a b c; do
  "$here/render-test.sh" --force-load "$g" "$@" || st=1
done
if [ "$st" = 0 ]; then
  echo "link-test: OK (all 29 archives force-loaded over three links, each drew frames with gpu-next and gpu)"
else
  echo "link-test: FAILED"
fi
exit "$st"

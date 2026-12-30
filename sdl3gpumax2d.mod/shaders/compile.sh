#!/bin/sh
set -eu
cd "$(dirname "$0")"
compile() {
    src=$1
    dst=$2
    shift 2
    glslangValidator -V "$@" "$src" -o "$dst"
    spirv-val "$dst"
}
compile draw.vert draw.vert.spv
compile compact.vert compact.vert.spv
compile draw.frag draw.frag.spv
for variant in clip multi; do
    set -- -DINSTANCE_CLIPS=1
    if [ "$variant" = multi ]; then set -- "$@" -DMULTI_TEXTURE=1; fi
    compile compact.vert "$variant.vert.spv" "$@"
    compile draw.frag "$variant.frag.spv" "$@"
done
python3 embed.py

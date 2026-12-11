#!/bin/sh
# 修 emcc 4.0.17 生成的 soluna.js 胶水代码：WebGPU 的 setBindGroup。
#
# 4.x 起 HEAPU32 是可增长视图，emscripten 生成的调用把「指针」当数组传：
#   pass.setBindGroup(groupIndex, group, (growMemViews(), HEAPU32), ptr>>2, count)
# 这个 5 参形态在浏览器里必崩；正确写法是传 subarray 视图，并且 group 失效时直接 return。
# 与 3rd/soluna/.github/actions/soluna/action.yml 的构建后处理保持一致（同一份命令）。
#
# 用法：sh tools/patch_wasm_glue.sh 3rd/soluna/bin/emcc/release/soluna.js
set -eu

js=${1:-}
if [ -z "$js" ] || [ ! -f "$js" ]; then
	echo "用法: $0 <path/to/soluna.js>" >&2
	exit 1
fi

if ! command -v perl >/dev/null 2>&1; then
	echo "需要 perl（apt-get install perl）" >&2
	exit 1
fi

# 压缩形态：单行、无空格
sed -i 's/setBindGroup(groupIndex,group,(growMemViews(),HEAPU32),dynamicOffsetsPtr>>2,dynamicOffsetCount)/setBindGroup(groupIndex,group,(growMemViews(),HEAPU32).subarray(dynamicOffsetsPtr>>2,(dynamicOffsetsPtr>>2)+dynamicOffsetCount))/g' "$js"

# 非压缩形态：单行、有空格
sed -i 's/setBindGroup(groupIndex, group, (growMemViews(), HEAPU32), ((dynamicOffsetsPtr) >> 2), dynamicOffsetCount)/setBindGroup(groupIndex, group, (growMemViews(), HEAPU32).subarray(((dynamicOffsetsPtr) >> 2), ((dynamicOffsetsPtr) >> 2) + dynamicOffsetCount))/g' "$js"

# 已经是 subarray 但缺 group 判空的两种排版
perl -0pi -e 's/var group=WebGPU\.getJsObject\(groupPtr\);if\(dynamicOffsetCount==0\)\{pass\.setBindGroup\(groupIndex,group\)\}else\{pass\.setBindGroup\(groupIndex,group,\(growMemViews\(\),HEAPU32\)\.subarray\(dynamicOffsetsPtr>>2,\(dynamicOffsetsPtr>>2\)\+dynamicOffsetCount\)\)\}/var group=WebGPU.getJsObject(groupPtr);if(!group){return}if(dynamicOffsetCount==0){pass.setBindGroup(groupIndex,group)}else{pass.setBindGroup(groupIndex,group,(growMemViews(),HEAPU32).subarray(dynamicOffsetsPtr>>2,(dynamicOffsetsPtr>>2)+dynamicOffsetCount))}/g' "$js"
perl -0pi -e 's/var group = WebGPU\.getJsObject\(groupPtr\);\n  if \(dynamicOffsetCount == 0\) \{\n    pass\.setBindGroup\(groupIndex, group\);\n  \} else \{\n    pass\.setBindGroup\(groupIndex, group, \(growMemViews\(\), HEAPU32\)\.subarray\(\(\(dynamicOffsetsPtr\) >> 2\), \(\(dynamicOffsetsPtr\) >> 2\) \+ dynamicOffsetCount\)\);\n  \}/var group = WebGPU.getJsObject(groupPtr);\n  if (!group) {\n    return;\n  }\n  if (dynamicOffsetCount == 0) {\n    pass.setBindGroup(groupIndex, group);\n  } else {\n    pass.setBindGroup(groupIndex, group, (growMemViews(), HEAPU32).subarray(((dynamicOffsetsPtr) >> 2), ((dynamicOffsetsPtr) >> 2) + dynamicOffsetCount));\n  }/g' "$js"

# 还有残留说明 emcc 输出格式变了，宁可构建失败也不要带着必崩的胶水发布
if grep -Fq 'setBindGroup(groupIndex,group,(growMemViews(),HEAPU32),dynamicOffsetsPtr>>2,dynamicOffsetCount)' "$js" \
	|| grep -Fq 'setBindGroup(groupIndex, group, (growMemViews(), HEAPU32), ((dynamicOffsetsPtr) >> 2), dynamicOffsetCount)' "$js"; then
	echo "soluna.js 里仍有未修复的 setBindGroup 调用：$js" >&2
	exit 1
fi

echo "patched WebGPU glue: $js"

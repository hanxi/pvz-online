# `load_sprites` 单上传槽位（已修复）

旧版 soluna 的 `render.lua` 用一个闭包变量承接待上传图集页；同一帧第二次
`load_sprites` 会覆盖前一次，前面的页永不建纹理，画到这些 sprite 时停帧、CPU 100%、
无 ERROR 日志。触发条件是前一次跨 ≥2 页，不是「同帧两次」本身。

上游 `f5b0ece try to fix #128` 改为按 texid 合并的待上传表，一次 `tex:update` 完成。
当前 pin `bf26cfc` 已包含；本项目启动/装包不再需要串行化。

仍成立的相关约束：每次 `load_sprites` 会重排重传最后一页（见
[issue-atlas-page-waste.md](issue-atlas-page-waste.md)），所以只在进场景前装载。

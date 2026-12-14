## 这次改了什么

<!-- 一句话说明目的；涉及多端时写清改了哪几端 -->

## 门禁

- [ ] `make verify` 通过（版本 / 电视清单 / 契约 / 文档口径 / Mac 编译 + 断言）
- [ ] 动了 Android / iOS 代码：`make verify-full` 通过（或说明为什么没跑）
- [ ] 动了共享层（`Sources/LumaDomain` 等）：三端编译都过，契约生成物没有 `--check` 漂移
- [ ] 动了电视清单 / 台号 / 节目单：`make smoke-android-tv` 与 Apple 端导入同一份分享包

## 文档

- [ ] 用户可见行为变了：更新了 README / 使用手册
- [ ] 版本号或发版流程变了：更新了 `docs/release/` 对应手册
- [ ] 新增或改动了检查项：更新了 `docs/development.md` §19
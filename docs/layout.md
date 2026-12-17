# Walkman Sync 目录调整说明

[项目首页](../README.md) · [本次代码审查](review.md)

本次把组件实现、资源、foobox 适配和测试分开。原有设备数据库、订阅、编码器配置及安装后的文件路径保持不变。已经安装的用户无需迁移配置。

## 文件迁移表

表中的项目根目录为 `walkman/`。以 `build/` 开头的旧路径相对于工作区根目录。

| 原位置 | 新位置 | 负责的功能 |
|---|---|---|
| 根目录的 `main.cpp`、`commands.cpp` | [src/](../src/) | 组件注册、菜单、设备轮询和面板命令 |
| 根目录的 `sync.h`、`transfer.cpp` | [src/](../src/) | 共享类型、传输调度、冲突处理和歌单发布 |
| `codecs.cpp`、`encode.cpp` | [src/audio/](../src/audio/) | 编码器参数、PCM、DSP 和转码 |
| `db.cpp`、`storage.cpp`、`portable.cpp` | [src/storage/](../src/storage/) | SQLite、磁盘卷及 MTP 读写 |
| `language.cpp`、`language.h`、`strings.inc` | [src/i18n/](../src/i18n/) | 语言选择与六种语言的文案 |
| `settings.cpp` | [src/ui/](../src/ui/) | 设置页、设备和编码器对话框 |
| `dialogs.rc`、`resource.h` | [resources/](../resources/) | Windows 对话框布局及控件编号 |
| `install-foobox.ps1`、`foobox-menu.js` | [integrations/foobox/](../integrations/foobox/) | foobox 菜单安装和运行脚本 |
| `build/codec QA/` 的编码及界面测试 | [tests/codec/](../tests/codec/) 和 [tests/ui/](../tests/ui/) | 编码测试、封面样本、模拟编码器、设置页自动化 |
| `build/verify/` 的 PowerShell 脚本 | [tests/host/](../tests/host/) | 便携版播放器的菜单、预览及传输测试 |

## 构建与安装路径

从包含 `walkman/`、`foobar2000/` 和 `pfc/` 的工作区根目录运行以下命令。构建使用 Visual Studio 2026 的 C++ 桌面工具链，包检查使用 Python 3。

```powershell
./walkman/build.ps1
python ./walkman/tests/package-check.py x64
./walkman/build.ps1 -Architecture x86
python ./walkman/tests/package-check.py x86
```

- [工程文件](../foo_walkman_sync.vcxproj) 逐项列出源码，`src/` 与 `resources/` 是头文件搜索目录。新增文件时同步更新 [Visual Studio 筛选器](../foo_walkman_sync.vcxproj.filters)，测试单独运行。
- [构建脚本](../build.ps1) 默认构建 x64，指定 `-Architecture x86` 时使用 Visual Studio 的 Win32 平台。脚本先检查对应架构输出目录中的三份 SDK 静态库，缺少时通过工程引用构建 SDK。也可用 `-PrebuiltSdkDir` 指定匹配架构的库目录。
- 中间文件按架构分别写入 `build/walkman/x64/obj/` 和 `build/walkman/x86/obj/`。
- 本地构建的安装包都名为 `foo_walkman_sync.fb2k-component`，分别位于 `build/x64/` 和 `build/x86/`。64 位包的 DLL 和 `foobox/` 放在包内的 `x64/` 下，32 位包则放在包的根目录。发布时统一使用 `foo_walkman_sync-<版本号>-<架构>.fb2k-component`，架构为 `x64` 或 `x86`。

## 测试目录的使用

[安装包检查](../tests/package-check.py) 会对照本次构建的 DLL 和两个脚本检查包内路径与内容，无需连接设备。其余脚本会启动播放器、修改测试配置或写入目标目录，只使用独立的便携版测试环境。

- `tests/codec/` 从 `build/verify/player/` 及 `build/verify/fixtures/` 读取测试宿主、编码器和音频。`batch-matrix.py standard` 测标准配置，`batch-matrix.py foobox` 还依赖已配置的 foobox。运行数据写入 `build/codec QA/`。
- `parallel-qa.py` 使用 `build/codec QA/parallel-encoder.exe`。需要重建时，在工作区根目录用 `csc /out:"build/codec QA/parallel-encoder.exe" walkman/tests/codec/parallel-encoder.cs` 编译。
- `tests/ui/` 的 `-TestDir` 和 `tests/codec/probe-menu.py` 的首个参数指向 `build/codec QA/` 下单次测试的目录。`tests/host/` 沿用原 `build/verify/` 内的专用配置和测试数据。

## 同步行为和目录索引回归

构建完成后在工作区根目录运行以下命令。

```powershell
python -X utf8 ./walkman/tests/host/review-qa.py
python -X utf8 ./walkman/tests/host/review-qa.py --arch x86
./walkman/tests/storage/index-qa.ps1
python -X utf8 ./walkman/tests/codec/parallel-qa.py
python -X utf8 ./walkman/tests/codec/batch-matrix.py standard
python -X utf8 ./walkman/tests/codec/batch-matrix.py foobox
```

- [歌单和音频回归](../tests/host/review-qa.py) 从 `build/verify/player/` 或 `build/verify/player-x86/` 复制对应位数的便携版程序，可用 `--player` 指定其他便携版目录。测试使用 `build/verify/fixtures/` 的样本和便携版的 FLAC 编码器。每次在 `build/walkman/review */` 新建配置和目标目录，只响应该测试进程的对话框。测试覆盖手动与自动同步、冲突处理、旧记录升级、改名、M3U8 重新导入、位深和 CUE 引用。需使用可启动 Windows 桌面程序的环境。
- [目录索引测试](../tests/storage/index-qa.ps1) 使用 Visual Studio C++ 编译 [模拟测试](../tests/storage/index-qa.cpp)，输出在 `build/walkman/index-qa/`。测试统计单个目录的查找请求，并检查新增、改名、删除、强制刷新和枚举中断。无需连接设备。
- [自动同步开关测试](../tests/codec/auto-gate.py) 的参数是标准编码矩阵本次输出的完整测试目录。请使用新生成的目录，避免旧文件影响断言。

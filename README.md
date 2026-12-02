# V86 Manager for HarmonyOS

V86 Manager 是一个运行在 HarmonyOS 上的本地 x86 虚拟机管理应用。它使用 [v86](https://github.com/copy/v86) WebAssembly 模拟器，在设备本地创建、启动和管理 32 位 x86 虚拟机。

应用不提供操作系统镜像，也不依赖云端虚拟机服务。用户自行准备合法授权的 IMG/ISO 镜像，虚拟机数据和磁盘文件全部保存在本地设备。

## 功能

- 本地创建和配置虚拟机
- 支持 IMG/ISO 作为软盘、光驱和硬盘镜像
- 支持 HDA/HDB 双磁盘
- 支持磁盘覆盖层、直接写入和外部 IMG 便携模式
- 支持 ACPI 开关、启动顺序和内存配置
- 支持虚拟机快照创建、恢复和删除
- 内嵌 ArkWeb 控制台，支持软键盘、全屏和横竖屏
- 适配手机、平板、2in1 和折叠屏窗口尺寸
- 全部数据本地处理，不上传虚拟机磁盘或配置

## 技术栈

- HarmonyOS 7 / API 26
- ArkTS / ArkUI
- ArkWeb `Web` 组件
- v86 WebAssembly 模拟器
- 本地回环 HTTP 服务（`127.0.0.1`）
- 本地文件系统与关系型数据库

## 环境要求

- DevEco Studio Release 26.0.1.450 或更高兼容版本
- HarmonyOS SDK 26.0.1 Release
- HarmonyOS 7（API 26）真机或模拟器
- Windows、macOS 或 Linux（推荐使用官方支持的 DevEco Studio 平台）

项目不使用 Beta 版 SDK 构建发布包。上架前请确认包内：

```json
{
  "apiReleaseType": "Release",
  "buildMode": "release",
  "debug": false
}
```

## 构建

在 DevEco Studio 中打开工程：

```text
File > Open > V86ManagerArkTS
```

确认 SDK 指向 HarmonyOS 26.0.1 Release，然后：

```text
Build > Build Hap(s)/APP(s) > Build APP(s)
```

命令行构建示例：

```powershell
$env:DEVECO_SDK_HOME="<HarmonyOS SDK 路径>"
$env:JAVA_HOME="<DevEco Studio jbr 路径>"

hvigorw assembleApp --mode project -p product=default -p buildMode=release
```

输出：

```text
build/outputs/default/*.app
entry/build/default/outputs/default/*.hap
```

## 签名

本仓库不包含任何签名证书、私钥或 Profile。

发布前需要在 DevEco Studio 的：

```text
File > Project Structure > Signing Configs
```

配置自己的：

- `.p12` 密钥库
- 发布证书 `.cer`
- 发布 Profile `.p7b`

签名材料和密码不得提交到仓库。

## 权限说明

应用声明以下权限：

| 权限 | 用途 |
|---|---|
| `ohos.permission.INTERNET` | 在设备本机 `127.0.0.1` 启动本地运行时服务 |
| `ohos.permission.FILE_ACCESS_PERSIST` | 持久化访问用户主动选择的外部 IMG/ISO 文件 |

`FILE_ACCESS_PERSIST` 属于受限能力，发布时需要根据实际使用场景申请 ACL 并在发布 Profile 中包含该权限。应用只访问用户通过系统文件选择器主动选择的文件，不扫描用户目录，不上传文件。

## 数据与隐私

- 不要求注册账号；
- 不包含广告、统计分析或推送 SDK；
- 不将虚拟机配置、磁盘内容或镜像文件上传到服务器；
- 本地运行时服务仅监听 `127.0.0.1`；
- 外部镜像 URI 和虚拟机配置保存在应用沙箱或用户指定的本地位置。

## 项目结构

```text
AppScope/                       应用级配置与图标
entry/
  src/main/
    ets/
      app/                     应用初始化
      hosting/                 本地运行时服务、虚拟机会话
      storage/                 磁盘、文件、数据库
      snapshots/               快照
      service/                 文件选择和外部镜像
      telemetry/               本地性能指标
      ui/                      ArkUI 页面与组件
      util/                    工具函数
    resources/
      base/                    资源与配置
      rawfile/v86/             v86 运行时、BIOS 和 Web 页面
hvigor/                         Hvigor 配置
licenses/                      第三方许可文本
```

## 使用说明

1. 准备合法授权的 IMG/ISO 镜像；
2. 打开应用，点击“新建虚拟机”；
3. 设置名称、内存、磁盘和启动镜像；
4. 创建后启动控制台；
5. 通过控制台完成安装或运行；
6. 在虚拟机页管理停止、快照和删除。

应用不内置 Windows、Linux 或其他操作系统镜像。请勿使用来源不明或未授权的镜像。

## 已知限制

- 仅支持 32 位 x86 虚拟机；
- v86 不提供完整的硬件虚拟化，性能和兼容性受 WebAssembly 限制；
- 部分旧操作系统需要特定的 BIOS、磁盘和启动配置；
- 大磁盘和直接写入模式的性能取决于设备存储；
- 发布/云测试设备需满足 API 26 的最低版本要求。

## 许可证

本项目采用 MIT License，详见 [LICENSE](LICENSE)。

第三方组件和字体的许可文本位于：

```text
licenses/
entry/src/main/resources/rawfile/licenses/
```

包括 v86（BSD-2-Clause）、SeaBIOS（LGPL-3.0）、HarmonyOS Sans、Lucide（ISC）等。

## 免责声明

本项目是本地虚拟机管理工具，不提供操作系统或软件授权。用户应自行确保导入的镜像、操作系统和软件具有合法授权。虚拟机运行、磁盘写入和快照恢复可能导致数据丢失，使用前请自行备份重要数据。

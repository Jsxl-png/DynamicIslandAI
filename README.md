<p align="center">
  <img src="assets/island.png" width="160" alt="灵动岛AI" />
</p>

<h1 align="center">灵动岛AI</h1>

<p align="center">作者：<b>Pgg</b> · 适配 iOS 15.0 - 17.3.1 全设备 · 无根 / 隐根</p>

长按侧边键唤醒 Siri，或者喊“嘿 Siri”说话，AI 的回答直接显示在展开的
灵动岛里，还能语音播报。默认接入**豆包（火山方舟）**，也能切换
**GPT（OpenAI）**或**自定义中转**。没有灵动岛的机型会在屏幕顶部
模拟一个灵动岛，同样能用。

## 功能

- 长按 Siri / “嘿 Siri”说话，灵动岛先展开显示“正在听…”，识别完显示
  “思考中…”，回答出来后展开显示全文（长回答可以上下滑动）
- 回答自动语音播报（可在设置里关），点一下灵动岛收起，
  长按灵动岛复制回答
- 默认隐藏原 Siri 界面：听写和回答时只显示灵动岛，原 Siri 的光球、
  回答卡片和 Siri 自己的语音都不出现（可在设置里关，关掉恢复原样）
- 服务商三选一：豆包（火山方舟，默认）、GPT（OpenAI）、自定义中转，
  切换入口就在设置面板最上方「AI 服务（点这里切换）」，打开面板就能看到，
  都是 OpenAI 兼容的 chat completions 接口
- 设置里可调：启用开关、接入 Siri 开关、隐藏原 Siri 界面、语音播报、显示问题、
  API Key、接口地址、模型、系统提示词、回答自动收起时间
- 修改设置立即生效，无需注销

## 兼容性

| 项目 | 说明 |
| --- | --- |
| 系统 | iOS 15.0 - 17.3.1 |
| 设备 | 全设备（arm64 + arm64e）；有灵动岛的机型贴合灵动岛展开，没有的在顶部模拟灵动岛 |
| 越狱 | 无根（rootless，`iphoneos-arm64`）/ 隐根（roothide，`iphoneos-arm64e`） |
| 依赖 | MobileSubstrate（或兼容注入器）、PreferenceLoader |

## 安装

到 [Releases](../../releases) 下载对应安装包，用 Sileo / Zebra / Filza 安装：

- 无根越狱（如 Dopamine、palera1n rootless）：`DynamicIslandAI-1.0.2-rootless.deb`
- 隐根越狱（如 roothide Dopamine、Bootstrap）：`DynamicIslandAI-1.0.2-roothide.deb`

装好注销一次，打开「设置 → 灵动岛AI」，填好下面的 API Key 就能用。

## 填 API Key（重要）

插件本身不带任何 Key，需要填你自己的。**ChatGPT / 豆包 App 的登录账号
不能直接当 API 用**，API 是单独开通、单独计费的。Key 只保存在你手机
本地的设置里，请求只发往你填的接口地址。

### 豆包（默认，火山方舟）

1. 打开火山引擎「火山方舟」控制台，开通大模型服务
2. 在方舟控制台创建 **API Key**，复制填到设置里的「API Key」
3. 在方舟控制台「推理接入点」里创建一个接入点（选一个豆包模型），
   把生成的 **`ep-` 开头的接入点 ID** 填到设置里的「模型」栏；
   也可以直接填模型 ID（默认预填的是 `doubao-1-5-pro-32k-250115`，
   能不能直连以你账号开通的模型为准，接入点 ID 最稳）
4. 接口地址保持默认 `https://ark.cn-beijing.volces.com/api/v3` 不用改

### GPT（OpenAI）

1. 在设置面板最上方点「AI 服务（点这里切换）」，选「GPT（OpenAI）」
2. 在 OpenAI API 平台开通计费、创建 API Key，填到「API Key」
3. 接口地址和模型会自动换成 `https://api.openai.com/v1` 和
   `gpt-4o-mini`，模型可以改成你账号能用的其他 GPT 模型

### 自定义中转

在设置面板最上方点「AI 服务（点这里切换）」选「自定义中转」，接口地址填中转站给的 Base URL
（OpenAI 兼容格式，插件会自动在后面拼 `/chat/completions`；
如果地址本身已经以 `/chat/completions` 结尾则直接使用），
模型和 Key 按中转站给的填。

## 设置说明

| 设置 | 说明 |
| --- | --- |
| 启用灵动岛AI | 总开关，关掉后完全不介入 Siri |
| 接入 Siri 语音 | 关掉后 Siri 恢复原样，灵动岛不再显示回答 |
| 隐藏原 Siri 界面 | 默认开。听写和回答时只显示灵动岛，原 Siri 界面、回答卡片和 Siri 自己的语音都隐藏，Siri 仍在后台听写；关掉恢复原 Siri 界面 |
| 语音播报回答 | 回答出来后用中文语音读出来 |
| 显示我问的问题 | 在回答上方小字显示你刚才问的话 |
| AI 服务（点这里切换，面板最上方） | 豆包（默认）/ GPT / 自定义中转；切换时接口地址和模型自动换成对应默认值，你自己改过的内容不会被覆盖 |
| API Key | 你自己的 Key，只存在手机本地 |
| 接口地址 / 模型 | 一般不用改；豆包的模型栏建议填 `ep-` 接入点 ID |
| 系统提示词 | 告诉 AI 用什么风格回答，默认简洁口语化 |
| 回答自动收起 | 回答显示多少秒后自动收起（3 - 30 秒） |

## 已知限制（说实话）

- 这是 SpringBoard 里的悬浮层模拟灵动岛展开效果，不是系统真正的
  Live Activity（实时活动），所以锁屏、息屏显示等系统特性没有
- 默认隐藏原 Siri 界面，只显示灵动岛；Siri 的会话仍在后台听写，
  语音识别用的还是 Siri 自己的，所以识别语言跟随你 Siri 的设置。
  隐藏是多层拦截（Siri 视图、光球、周期扫描、吞掉 Siri 的界面/语音
  命令），个别系统版本上唤醒瞬间可能闪一下原界面，遇到了请反馈
  系统版本；设置里关掉「隐藏原 Siri 界面」即可恢复原样
- 语音提问时，Siri 的原生请求可能仍在后台执行（比如你说“定个五分钟
  闹钟”，Siri 可能真的把闹钟定上，同时灵动岛里显示 AI 的回答）。
  这个插件最适合问答类问题；打字问 Siri（Type to Siri）则只走 AI
- 回答速度取决于你选的服务和网络；没填 Key、Key 错了、模型名不对时，
  灵动岛里会显示具体的错误提示

## 自己编译

需要 [roothide/theos](https://github.com/roothide/theos)（隐根打包必需，
无根也能用它）和 iPhoneOS 16.5 SDK，部署目标 iOS 15.0：

```sh
export THEOS=~/theos
python3 assets/generate_icon.py   # 生成灵动岛头像（需要 Pillow）
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
```

推送到 `main` 分支后，GitHub Actions 也会自动打包两个 deb 并发布到 Releases。

## 原理

插件注入 SpringBoard。Siri 负责听和转文字，插件在 Siri 的连接对象
（`AFConnection`）上拿到识别出的文本，发给设置里配置的 OpenAI 兼容
接口（豆包 / GPT / 中转），再把回答画在一个贴合灵动岛位置的悬浮
窗口里。私有类都按名字查找、存在才 Hook，识别文本用防御式 KVC
提取，跨 iOS 15 - 17.3.1 尽量稳。隐藏原 Siri 界面不拦截 Siri 的
呈现和会话（听写照常），只隐藏其视图、光球并吞掉 Siri 发往界面的
回答/语音命令。

## License

MIT © Pgg

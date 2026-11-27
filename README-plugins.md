# iDuanJu 插件合集（红果 / 黄果 / 视频站 / 漫画）

纯 JS idj1 插件，可在支持 idj1 的 iDuanJu 客户端里一键导入；App 本身不内置任何插件。

本分支是本 Fork（`dashitongzhi/iDuanJu`）的插件发布分支：除上游已有的 16 个插件外，
另含本 Fork 独有的 `ehentai`、`picacg` 漫画插件，以及带账号登录能力的增强版 `jm18comic`。

## 一键导入（推荐，订阅里包含全部 18 个插件）

我的 → 插件 → 添加订阅地址，粘贴：

```
https://raw.githubusercontent.com/dashitongzhi/iDuanJu/plugin/subscription.json
```

订阅添加后，点订阅里的「全部安装」即可一次装好所有可见插件（成人插件需要先在「片源管理」解锁成人内容；
「全部安装」需要 1.6b41 / 1.6.41-android 及以上，旧版本可逐个安装）。之后点「检查更新」即可拿到新版本。

## 单独导入

我的 → 插件 → 从网址添加，粘贴对应链接：

- 红果短剧：`https://raw.githubusercontent.com/dashitongzhi/iDuanJu/plugin/plugin-packages/hongguo.idjplugin`
- 黄果短剧：`https://raw.githubusercontent.com/dashitongzhi/iDuanJu/plugin/plugin-packages/huangguo.idjplugin`
- 其余 16 个：`https://raw.githubusercontent.com/dashitongzhi/iDuanJu/plugin/plugin-packages/<名字>.idjplugin`

也可以下载 `.idjplugin` 文件后从文件导入。

## 插件清单

| 插件 | 类型 | 说明 |
| --- | --- | --- |
| 红果短剧 | 短剧 | 网页榜单调目录，App 签名通道取全集播放地址；支持官方弹幕 |
| 黄果短剧 | 短剧 | AI 站 + 视频站 + App 源三路子源（含成人内容） |
| 91Porn / Eporner / Hanime1 / HQPorner / Jable / Pornhub / RedTube / XNXX / XVideos / YouPorn | 长视频（18+） | 与上游同名的 `.idjplugin` 整包 |
| MissAV | 长视频（18+） | 本 Fork 的增强版：从页面解析真实 CDN 主机并并发探测 `c.surrit.com` 等线路 |
| E-Hentai / ExHentai | 漫画（18+） | 本 Fork 独有：E-Hentai 画廊、详情与章节阅读 |
| 哔咔漫画 (PicACG) | 漫画（18+） | 本 Fork 独有：HMAC 签名登录、收藏与阅读 |
| 18comic 禁漫 | 漫画（18+） | 本 Fork 增强版：带账号登录（密码存本机钥匙串）与收藏 |
| Komikindo / Manga18fx | 漫画（18+） | 与上游同名的 `.idjplugin` 整包 |

成人插件默认隐藏，需在「片源管理」打开成人内容 / 成人漫画开关后才会显示并安装。

## 目录结构（本分支）

```
PluginsSrc/                    插件源码（本 Fork 维护的 5 个漫画插件）
  ehentai/ picacg/ jm18comic/ komikindo/ manga18fx/
plugin-packages/*.idjplugin     打包产物，供上面的链接直接安装（18 个）
subscription.json               订阅清单（18 个插件）
```

修改 `PluginsSrc` 下的源码后重新打包：

```
python3 scripts/pack-plugins.py /tmp/idjplugins
cp /tmp/idjplugins/*.idjplugin plugin-packages/
```

`hongguo` / `huangguo` 以及视频站的包沿用上游同名整包；上游仓库未提供其源码。

# AGENT.md — Vector Mark 的构建、CI 与发布约定

> 给接手这个仓库的 AI / 协作者看的操作手册：改代码、发版本、维护 CI 之前先读这一页。
> 最后更新：2026-12-27（0.3.1 发布完成时）。姊妹项目 `phone-paste` 有一份同构的 AGENT.md，两者共享同一套 CI 流程，差别只在依赖与测试方式。

## 1. 项目速览

| 项 | 值 |
| --- | --- |
| 语言 / 框架 | Vala + GTK4 + Cairo / Pango / GdkPixbuf，主逻辑 `vector-mark.vala`；`rsvg_loader.c` 运行时 `dlopen("librsvg-2.so.2")` 渲染导入 SVG（无需 `librsvg2-devel`，只需运行时 `librsvg2` / `librsvg2-2`） |
| 构建系统 | Meson（`meson setup builddir && ninja -C builddir`） |
| 产物 | `/usr/bin/vector-mark`、desktop 文件、SVG 图标、metainfo、`.vmark` MIME 定义、6 种语言 `.mo` |
| 构建依赖 | `valac` `meson` `ninja` `gettext` `gtk4-devel` `cairo-devel` `gdk-pixbuf2-devel` `pango-devel` `librsvg2`（Debian 侧是 `libgtk-4-dev` 等和 `librsvg2-2`；自测含 SVG 渲染，构建环境必须已安装运行时 librsvg） |
| 测试 | Meson 测试 `core-self-test` → 程序自带 `--self-test`，**无显示环境下用 `xvfb-run` 跑** |
| 打包 | `vector-mark.spec`（Fedora 45）+ `debian/`（Ubuntu 26.10） |
| 仓库 | `git@github.com:eexpress/vector-mark.git`，默认分支 `main`，SSH 直推，不用 gh 登录 |

## 2. 版本号：只有这 5 处，必须同步

| 文件 | 字段 | 备注 |
| --- | --- | --- |
| `meson.build` | `version: 'X.Y.Z'` | `project()` 里 |
| `vector-mark.spec` | `Version:` + `Release: 1` + 新 `%changelog` 条目 | 新 tag 首次发布的 `Release` 必须是 `1` |
| `debian/changelog` | 首行 `vector-mark (X.Y.Z-1) stonking; urgency=medium` | 新条目放最上面 |
| `vector-mark.metainfo.xml` | `<release version="X.Y.Z" ...>` | 必须存在对应条目，AppStream 靠它显示版本 |
| `CHANGELOG.md` | `## [X.Y.Z] - YYYY-MM-DD` 小节 | 正文原样进入 GitHub Release |

`.github/scripts/prepare_release.py` 逐项校验以上 5 处与 tag 一致，并检查 tag 是**注解标签**。任一不符，`verify` 直接失败，构建不启动。

## 3. 发布一个版本的标准动作

```bash
# 1) 改代码 → 本地构建 + 自测（见第 4 节）
# 2) 同步第 2 节的 5 处版本号 + 写 CHANGELOG
# 3) 提交并推送
git add -A && git commit -m "release: 0.3.1 ……"
git push origin main

# 4) 注解标签（轻量标签会被 CI 拒绝）
git tag -a v0.3.1 -m "Vector Mark 0.3.1" -m "一句话说明 + 详见 CHANGELOG.md"
git push origin v0.3.1
```

推标签即触发 `.github/workflows/release.yml`：`verify → build-rpm / build-deb（并行）→ release`。Release 自动生成，无需人工上传。重跑用 Actions → Release → Run workflow，输入已存在的注解标签（幂等）。

## 4. 本地构建与自测

```bash
meson setup builddir --buildtype=debugoptimized   # 或复用已有 builddir
ninja -C builddir
xvfb-run -a meson test -C builddir                # 等价于 vector-mark --self-test
```

打包（本地只打 RPM；DEB 只在 CI 的 `ubuntu:26.10` 容器里构建，属于发版前的测试产物，本地不生成）：

```bash
top=$(rpm --eval %_topdir)                                   # 顶层目录由 ~/.rpmmacros 的 %_topdir 决定
tar --exclude='./.git' --exclude='./builddir' -czf "$top/SOURCES/vector-mark-0.3.1.tar.gz" \
    --transform "s,^\.,vector-mark-0.3.1," .
cp vector-mark.spec "$top/SPECS/" && rpmbuild -ba "$top/SPECS/vector-mark.spec"   # Fedora 45 本机
rm -f "$top/SOURCES/vector-mark-0.3.1.tar.gz"                # tarball 只是中间产物，打完即删
```

`%check` 与 `debian/rules` 的 `override_dh_auto_test` 都会在 `xvfb-run` 下跑 `--self-test`，所以**无图形界面的容器里也能构建**——新增测试时保持这一点。

本地产物（`*.rpm` / `*.deb` / `builddir/`）一律不提交，`.gitignore` 已覆盖；仓库根目录放的那份 RPM 只是本地安装用，不属于仓库内容。

## 5. CI 工作流结构

| 作业 | 镜像 | 做什么 | 参考耗时（0.3.1 实际） |
| --- | --- | --- | --- |
| `verify` | ubuntu-latest | 注解标签 + 5 处版本一致性 + 从 CHANGELOG 抽 Release 说明 | 5s |
| `build-rpm` | `fedora:45` 容器 | `git archive` → `rpmbuild -ba`（`%check` 在 Xvfb 下自测）→ `rpm -qp --info` | 1m22s |
| `build-deb` | `ubuntu:26.10` 容器 | `git archive` → `dpkg-buildpackage`（`dh_auto_test` 在 Xvfb 下自测）→ `dpkg-deb --info` | 1m00s |
| `release` | ubuntu-latest | 两个包 + `SHA256SUMS`，`gh release create/edit` | 14s |

源码用 `git -C /src archive HEAD` 取干净树；构件名在 `release` 作业里用通配严格校验（`vector-mark-${VERSION}-*.fc45.x86_64.rpm`、`vector-mark_${VERSION}-*_amd64.deb`），不符即失败。

## 6. 踩过的坑（别再重复）

**① `rpmbuild -ba` 结束会删掉 `BUILD/`，不要事后再去里面找二进制。**
`rpmbuild` 收尾的 `rmbuild` 阶段执行 `rm -rf BUILD/<pkg>-<ver>-build`。要做"装完能跑"的冒烟测试，就用产物本身：`dnf install ./x.rpm` 后跑 `/usr/bin/<pkg> --self-test` 或 `--help`，或者 `rpm2cpio … | cpio -idm` 解到临时目录再跑。
姊妹项目 phone-paste 就是踩了这个坑导致首轮 CI 挂在 `test -n ''`（RPM 其实已构建成功）。

**② `set -o pipefail` 下不要写 `cmd | grep -q` / `cmd | head -n 1`。**
下游提前退出会让上游吃 SIGPIPE（141），`pipefail` 把整条管道判失败，日志里只剩一句莫名其妙的 exit 1。
用 `find … -print -quit`，或先落盘 `cmd > /tmp/x.txt` 再 `grep -q … /tmp/x.txt`。

**③ GitHub 作业日志必须登录才能看。**
看不日志时别猜：容器输出重定向到 `build-rpm.log` / `build-deb.log`，失败时尾部写 `$GITHUB_STEP_SUMMARY`，并逐行发 `::error title=...::` annotation。这段调试设施要保留。

**④ 标签必须是注解标签**（`git tag -a`）。重发同一版本先 `git push --delete origin v0.3.1` 再推。

**⑤ Release 幂等**：`gh release view` 判断存在则 `edit` + `upload --clobber`，不允许"已存在就报错"。

**⑥ 仓库不跟踪预编译包**；README 徽章指向
`https://github.com/eexpress/vector-mark/releases/latest/download/<固定文件名>`，`latest` 不要换成具体 tag。

**⑦ `actions/checkout@v4`、`actions/upload-artifact@v4` 会有 Node 20 弃用 warning**（被强制跑在 Node 24）。升级 `@v5` 要单独验证，别混在发版里。

## 7. 两个项目的 CI 对比与本项目差异

流程骨架（verify → 两个容器构建 → release）与 `phone-paste` 完全一致，差别只在项目自身：

| 维度 | Vector Mark | phone-paste |
| --- | --- | --- |
| 测试 | 有 Meson 测试，`--self-test` 可在 Xvfb 下跑，RPM `%check` 与 DEB `dh_auto_test` 都执行 | 无测试套件；`--selftest` 需要 `/dev/uinput`，只能人工在桌面跑，CI 只做 `--help` 冒烟 |
| 额外构建依赖 | cairo / gdk-pixbuf / pango / Xvfb | `libqrcodegen` |
| 版本校验点 | 5 处（多一个 `metainfo.xml`） | 4 处 |
| 打包发型版 | 相同：`fedora:45` + `ubuntu:26.10` | 相同 |

## 8. 最佳 CI 流程（提炼版，可直接套用到新项目）

1. **先校验后构建**：tag 类型 + 版本一致性 + CHANGELOG 小节放在最便宜的作业里，几秒失败。
2. **在官方发行版容器里构建**：`fedora:45` 出 RPM、`ubuntu:26.10` 出 DEB，与目标环境一致。
3. **从 `git archive` 的干净树构建**，不用工作区。
4. **有测试就在容器里跑**（无显示环境套 `xvfb-run`），没有测试就做"装完能跑"的冒烟；**永远拿打包产物做冒烟，不要碰 `BUILD/`**。
5. **失败必须自证**：日志落盘 → step summary + annotation。
6. **Release 交给 CI**：两个包 + `SHA256SUMS`，说明取自 CHANGELOG，已存在则覆盖。
7. **仓库只放源码**：安装包、构建目录进 `.gitignore`。
8. **发版只有一条路**：不接受"这次手动传一下"的例外。

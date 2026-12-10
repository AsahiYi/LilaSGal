# logs/ 说明

本目录当前只有 **复述**（TRANSCRIPT），没有原始文件。

## 为什么

采集点在**构建机的 iOS 模拟器沙盒**里：

```
<模拟器数据目录>/Containers/Data/Application/<容器>/Documents/Logs/last_launch.log
<模拟器数据目录>/Containers/Data/Application/<容器>/Documents/dumped/*.txt
```

采集机当前**关闭**（SSH 连接被拒），所以这一轮取不出原始文件。按你「不用起 VM，把上次失败的 logs 上传或者你复述一下」的指示，这里做的是**逐文件复述**，并标了每条能确定到什么程度。

## 原始文件清单（等 VM 起来后应按此清单整目录拷出）

| 文件名 | 写入者 | 内容 |
|---|---|---|
| `Logs/last_launch.log` | App + 引擎 spdlog | 启动诊断、`open()` 结果、TJS 异常堆栈 |
| `dumped/startup_error.txt` | `#52` | `startup.tjs` 被吞掉的异常原文 |
| `dumped/readfail.txt` | `#68` | `hr/member/obj/objthis/ip/ty` |
| `dumped/nullread.txt` | `#53` | 空对象读 + 寄存器快照 |
| `dumped/nullthrow.txt` | `#67` | `TJSThrowNullAccess` 的调用者符号 |
| `dumped/padmap_shim.txt` | `#70` | 垫片是否执行 |
| `dumped/globalfb.txt` | `#69` | 空帧槽回退 global 的命中记录 |
| `dumped/menuread.txt` | `#65` | 每次读 `MenuItem` 的 ip / 类型 / 对象 |
| `dumped/gpdnil.txt` | `#59`（需 `LILAS_PROBE_GPD=1`） | 空对象读的精确指令 ip |
| `dumped/newtrace.txt` | `#56` | `CreateNew` 类实例化 + null objthis 进入 |
| `dumped/exec2.txt` | `#51` | 每次脚本执行的名称与解析路径 |
| `dumped/exec.txt` | `#50` | 执行计数（跨会话连续性） |
| `dumped/dbgwin.txt` | `#47`（只读，门控） | 每会话 global 指纹 |
| `dumped/setfail.txt` | `#46` | 属性写入失败现场 |
| `dumped/callring.txt` | `#54` | 调用环（**已知无效**，未命中） |

## 采集命令（VM 起来后一条做完）

```bash
C=$(xcrun simctl get_app_container booted com.lilasgal.app data)
mkdir -p ~/evidence-$(date +%Y%m%d)
cp "$C/Documents/Logs/last_launch.log" ~/evidence-$(date +%Y%m%d)/
cp -R "$C/Documents/dumped" ~/evidence-$(date +%Y%m%d)/
tar czf ~/evidence-$(date +%Y%m%d).tar.gz -C ~ evidence-$(date +%Y%m%d)
```

## 一条纪律

高频探针（`#59`/`#65`/`#63`）会写上万行，**改变时序、把崩溃掩盖掉**。重采时：

- 只开 `LILAS_PROBE_GPD=1` 的那一次不要和其他结论混用；
- 每次采集前 `rm -rf dumped/`，否则数据会跨运行混杂（Claude 在 QK-REVIEW 里也点过这条）。

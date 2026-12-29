# AGENTS.md — docs 参考文档

参考文档、分析资料与图片素材。功能输入不放在本目录。

## 包依赖清单

已迁移到功能目录：

- `../lib/requirements/apt.txt` — APT 包，由 `bin/apt_install.sh` 读取
- `../lib/requirements/pip.txt` — Python 包，由 `bin/pip_install.sh` 读取

## 指南

- `julab_settings.md` — Jupyter Lab 配置指南（中文语言包、LSP、Cling C++ 内核、远程连接）
- `openmc_settings.md` — OpenMC（蒙特卡洛中子输运）在 WSL2/Ubuntu 上的安装指南（清华/中科大镜像、源码编译、截面数据）
- `form_remediation_20260928.md` — configure 仓库 form 合规整改记录、映射与验证证据
- `form_configure_20261020.md` — configure 本轮 form 收尾记录（结构审计、语法与脚本回归、快照校验）
- `form_configure_20261031.md` — form 审计、快照/镜像修复、验证证据与恢复方式
- `form_configure_20261229.md` — form 审计、README/docs 索引整改、complex库 术语统一、用户/开发者澄清与 simple库/complex库 12 维作用域覆盖

## 分析与报告

- `analy_configure_20260818.tex` / `.pdf` — configure 仓库整体分析报告（主体结构、各部分关系、项目思路）
- `analy_agent_configure_20260909.tex` / `.pdf` — configure agent 增强分析及 OMX 对比报告
- `pure_configure_20260818.tex` / `.pdf` — configure 核心部分穷尽剖析报告（shell 配置仓库独特机制）
- `report_co_op_cl_20261021.md` — co / op / cl 三系启动器对比分析报告

## 图片素材

`background.jpeg`（桌面壁纸）、`classicAvatar.png`（头像）、`clqcd.png`（CLQCD logo）、`desktop.png`（桌面截图）——静态资源，被配置或文档引用。

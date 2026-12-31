import BistreCore
import Cocoa
import SwiftUI

enum PreferencesTab: Int, CaseIterable, Identifiable {
    case general = 0
    case backendNetwork = 1
    case engineConfig = 2
    case advanced = 3

    var id: Int { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .backendNetwork: return "network"
        case .engineConfig: return "slider.horizontal.3"
        case .advanced: return "wrench.and.screwdriver"
        }
    }

    var title: String {
        switch self {
        case .general: return L10n.t("通用", "General")
        case .backendNetwork: return L10n.t("连接与目录", "Connection")
        case .engineConfig: return L10n.t("生成与内存", "Generation")
        case .advanced: return L10n.t("高级", "Advanced")
        }
    }
}

struct PreferencesRootView: View {
    @ObservedObject var model: PreferencesViewModel
    private let bistreInk = Color(red: 0.710, green: 0.427, blue: 0.239) // #b56d3d

    var body: some View {
        VStack(spacing: 0) {
            topTabBar
                .padding(.top, 16)
                .padding(.bottom, 12)
                .padding(.horizontal, 20)

            Divider()
                .opacity(0.5)

            Group {
                switch model.selectedTab {
                case .general:
                    generalTab
                case .backendNetwork:
                    backendNetworkTab
                case .engineConfig:
                    engineConfigTab.disabled(!model.yamlLoaded)
                case .advanced:
                    advancedTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.5)

            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .disabled(model.isSaving || model.isPatchingLocale)
        .tint(bistreInk)
        .id(model.l10nVersion)
    }

    // MARK: - Top Tab Bar

    private var topTabBar: some View {
        HStack(spacing: 4) {
            ForEach(PreferencesTab.allCases) { tab in
                let isSelected = (model.selectedTab == tab)
                Button {
                    model.selectedTab = tab
                    if tab == .advanced {
                        model.refreshLocaleStatus()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? bistreInk : Color.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? bistreInk.opacity(0.13) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    // MARK: - Tab 0: General

    private var generalTab: some View {
        Form {
            Section(L10n.t("外观与语言", "Appearance & Language")) {
                Picker(L10n.t("界面语言", "Language"), selection: $model.appLanguage) {
                    ForEach(AppLanguage.allCases, id: \.self) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Picker(L10n.t("首选终端", "Terminal App"), selection: $model.preferredTerminal) {
                    ForEach(PreferredTerminal.allCases, id: \.self) { term in
                        Text(term.displayName).tag(term)
                    }
                }
                Toggle(L10n.t("紧凑标题栏（增大纵向画布空间）", "Compact titlebar (more canvas space)"), isOn: $model.compactTitlebar)
            }

            Section(L10n.t("行为与系统集成", "Behavior & System")) {
                Toggle(L10n.t("全局呼出 / 隐藏快捷键 (⌃⌥I)", "Global toggle hotkey (⌃⌥I)"), isOn: $model.globalHotkeyEnabled)
                Toggle(L10n.t("生图期间阻止 Mac 休眠", "Prevent Mac sleep while generating"), isOn: $model.preventSleepWhileBusy)
                Toggle(L10n.t("任务进行中或队列未知时确认退出", "Confirm quit for active or unknown queues"), isOn: $model.smartQuitProtection)
                Toggle(L10n.t("自动静默检查更新（Bistre 与 InvokeAI）", "Automatically check for updates"), isOn: $model.autoCheckUpdates)
                Toggle(L10n.t("开机自动启动 Bistre", "Launch Bistre at login"), isOn: $model.launchAtLogin)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 1: Backend & Network

    private var backendNetworkTab: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Text(L10n.t("InvokeAI 目录", "InvokeAI Root"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.invokeRoot, prompt: Text("~/InvokeAI"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 245)
                    Button(L10n.t("选择…", "Browse…")) {
                        model.browseDirectory(initial: model.invokeRoot) { path in
                            model.invokeRoot = path
                        }
                    }
                }
                .disabled(isDevPreview)
                if isDevPreview {
                    Text(L10n.t("离线预览，未连接安装目录。", "Offline preview. No installation connected."))
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.isLoadingRoot {
                    Label(L10n.t("正在检查目录…", "Checking directory…"), systemImage: "folder")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label(model.isRootValid
                          ? L10n.t("已检测到 InvokeAI 环境", "InvokeAI installation found")
                          : L10n.t("未找到 .venv/bin/invokeai-web，请检查目录", "Missing .venv/bin/invokeai-web"),
                          systemImage: model.isRootValid ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(model.isRootValid ? Color.secondary : Color.red)
                }

                HStack {
                    if let current = model.runningPort, String(current) != model.portText {
                        Text(L10n.t("当前端口 \(current) · 下次启动", "Active port \(current) · Next start"))
                    } else {
                        Text(L10n.t("服务端口", "Server Port"))
                    }
                    Spacer()
                    TextField("", text: $model.portText, prompt: Text("9090"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                }

                Toggle(L10n.t("允许局域网访问 (0.0.0.0)", "Allow LAN access (0.0.0.0)"), isOn: $model.allowLANAccess)
            } header: {
                Text(L10n.t("运行环境", "Runtime"))
            }

            Section(L10n.t("存储目录", "Storage Directories")) {
                HStack(spacing: 8) {
                    Text(L10n.t("模型目录", "Models Dir"))
                    Spacer(minLength: 8)
                    Text(model.yamlModelsDir.isEmpty ? L10n.t("跟随引擎", "Default") : L10n.t("手动指定", "Custom"))
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("", text: $model.yamlModelsDir, prompt: Text("models"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 188)
                    Button(L10n.t("选择…", "Browse…")) {
                        model.browseDirectory(initial: model.yamlModelsDir) { model.yamlModelsDir = $0 }
                    }
                }
                HStack(spacing: 8) {
                    Text(L10n.t("出图目录", "Outputs Dir"))
                    Spacer(minLength: 8)
                    Text(model.yamlOutputsDir.isEmpty ? L10n.t("跟随引擎", "Default") : L10n.t("手动指定", "Custom"))
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("", text: $model.yamlOutputsDir, prompt: Text("outputs"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 188)
                    Button(L10n.t("选择…", "Browse…")) {
                        model.browseDirectory(initial: model.yamlOutputsDir) { model.yamlOutputsDir = $0 }
                    }
                }
            }
            .disabled(!model.yamlLoaded)

            Section {
                Picker(L10n.t("PyPI 镜像源", "PyPI Mirror"), selection: $model.pypiMirrorPreset) {
                    ForEach(PyPIMirrorPreset.allCases, id: \.self) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                if model.pypiMirrorPreset == .custom {
                    TextField("", text: $model.customPyPIIndexURL, prompt: Text("https://pypi.tuna.tsinghua.edu.cn/simple"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }

                Picker(L10n.t("模型镜像 (HF)", "HF Mirror"), selection: $model.hfMirrorPreset) {
                    ForEach(HFMirrorPreset.allCases, id: \.self) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                if model.hfMirrorPreset == .custom {
                    TextField("", text: $model.customHFEndpoint, prompt: Text("https://hf-mirror.com"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 8) {
                    Text(L10n.t("模型下载代理", "Download Proxy"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.downloadProxy, prompt: Text("http://127.0.0.1:7890"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                    Button(L10n.t("系统代理", "Detect")) {
                        model.detectSystemProxy()
                    }
                }
            } header: {
                Text(L10n.t("镜像源与下载代理", "Mirrors & Download Proxy"))
            } footer: {
                Text(L10n.t(
                    "HF 镜像加速 Hugging Face 且不耗代理流量；下载代理可选，用于 Civitai / 直链来源（留空即直连）。修改后需重启 InvokeAI 生效。",
                    "HF Mirror accelerates Hugging Face without proxy traffic. Download Proxy is optional for Civitai/direct URLs. Restart InvokeAI to apply network changes."
                ))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 2: Engine Config (invokeai.yaml)

    private var engineConfigTab: some View {
        Form {
            Section(L10n.t("统一内存与精度", "Unified Memory & Precision")) {
                Picker(L10n.t("计算精度 (precision)", "Precision"), selection: $model.yamlPrecision) {
                    ForEach(["auto", "float32", "float16", "bfloat16"], id: \.self) { opt in
                        Text(opt).tag(opt)
                    }
                }
                HStack {
                    Text(L10n.t("工作显存预留 (GB)", "Working Memory (GB)"))
                    Spacer()
                    Text(model.yamlDeviceWorkingMemGB.isEmpty ? L10n.t("跟随引擎", "Default") : L10n.t("手动指定", "Custom"))
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("", text: $model.yamlDeviceWorkingMemGB, prompt: Text("3"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                }
                HStack {
                    Text(L10n.t("模型缓存保活 (分钟)", "Model Cache Keep-Alive (min)"))
                    Spacer()
                    Text(model.yamlModelCacheKeepAliveMin.isEmpty ? L10n.t("跟随引擎", "Default") : L10n.t("手动指定", "Custom"))
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("", text: $model.yamlModelCacheKeepAliveMin, prompt: Text("0"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                }
                Toggle(L10n.t("会话后清理显存", "Clear VRAM after session"), isOn: $model.yamlClearVramAfterSession)
                Toggle(L10n.t("自动分块解码（大图省内存）", "Auto tiled decode"), isOn: $model.yamlAutoTiledDecode)
                Toggle(L10n.t("启用模型分段加载", "Enable partial loading"), isOn: $model.yamlEnablePartialLoading)
            }

            Section {
                Toggle(L10n.t("多用户登录模式 (multiuser)", "Multiuser mode"), isOn: $model.yamlMultiuser)
                Toggle(L10n.t("启用图片索引", "Enable image index"), isOn: $model.yamlImageIndexEnabled)
                Toggle(L10n.t("启动时清空队列", "Clear queue on startup"), isOn: $model.yamlClearQueueOnStartup)
                Toggle(L10n.t("启动时扫描模型目录", "Scan models on startup"), isOn: $model.yamlScanModelsOnStartup)
            } header: {
                Text(L10n.t("启动与后台行为", "Startup & Background"))
            } footer: {
                Text(L10n.t(
                    "无损保留 invokeai.yaml 原有注释与未纳管字段（跳过 host / port），仅写入改动项，重启后生效。",
                    "Preserves existing comments and unmanaged keys in invokeai.yaml (skipping host/port). Only edited fields are written. Restart to apply."
                ))
            }

            Section {
                HStack {
                    Button(L10n.t("恢复默认", "Reset Defaults")) {
                        model.resetYamlDefaults()
                    }
                    Spacer()
                    Button(L10n.t("打开 invokeai.yaml", "Open invokeai.yaml")) {
                        model.openYamlFile()
                    }.disabled(isDevPreview)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 3: Advanced

    private var advancedTab: some View {
        Form {
            Section(L10n.t("调试与启动参数", "Debugging & CLI")) {
                HStack(spacing: 8) {
                    Text(L10n.t("额外启动参数", "Extra CLI Args"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.extraLaunchArgs, prompt: Text(L10n.t("可选，例如 --web-legacy", "Optional, e.g. --web-legacy")))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                }
                Toggle(L10n.t("启用 Web 检查器（前端右键检查元素）", "Enable Web Inspector (Inspect Element)"), isOn: $model.webInspectorEnabled)
            }

            Section {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("增强简体中文界面补丁", "Enhanced Simplified Chinese Patch"))
                            .font(.system(size: 13, weight: .medium))
                        Text(
                            model.localePatchApplied
                                ? L10n.t("当前状态：已应用（基准 InvokeAI \(WebUILocalePatcher.baseInvokeVersion)）", "Status: Applied (base InvokeAI \(WebUILocalePatcher.baseInvokeVersion))")
                                : L10n.t("当前状态：未应用（基准 InvokeAI \(WebUILocalePatcher.baseInvokeVersion)）", "Status: Not applied (base InvokeAI \(WebUILocalePatcher.baseInvokeVersion))")
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.t("应用补丁", "Apply")) {
                        model.applyZhLocalePatch()
                    }
                    .disabled(!model.localePatchHasBundle || model.isPatchingLocale)

                    Button(L10n.t("恢复原版", "Restore")) {
                        model.restoreZhLocalePatch()
                    }
                    .disabled(!model.localePatchHasBackup || model.isPatchingLocale)
                }

                if let msg = model.localeStatusMessage {
                    HStack(spacing: 8) {
                        Text(msg)
                            .font(.system(size: 11.5))
                            .foregroundStyle(bistreInk)
                        Spacer(minLength: 6)
                        Button(L10n.t("强制刷新页面", "Force Reload")) {
                            model.onHardReloadWebUI?()
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text(L10n.t("InvokeAI WebUI 中文界面", "InvokeAI WebUI Localization"))
            } footer: {
                Text(L10n.t(
                    "以 InvokeAI 7.0.1 官方中文包为基础，AI 补译未经人工校对。恢复前校验文件，应用或还原后请按 ⌘⇧R 刷新。",
                    "Based on InvokeAI 7.0.1 Chinese resources with unreviewed AI additions. Restore checks file integrity. Press ⌘⇧R to reload."
                ))
            }

            Section(L10n.t("运行日志", "Logs")) {
                HStack {
                    Text(L10n.t("日志目录", "Logs Folder"))
                    Spacer()
                    Text(isDevPreview ? L10n.t("仅内存", "Memory only") : "~/Library/Logs/Bistre")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(L10n.t("在访达中打开", "Reveal")) {
                        model.openLogsFolder()
                    }.disabled(isDevPreview)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            if isDevPreview {
                Text(L10n.t("Bistre Dev · 修改不会保存", "Bistre Dev · Changes are temporary"))
                    .font(.caption).foregroundStyle(.secondary)
            } else if let error = model.settingsError {
                Text(error).font(.callout).foregroundStyle(.red).lineLimit(2).help(error)
            } else if let feedback = model.saveFeedbackText {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 12))
                    Text(feedback)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            } else {
                Button("Bistre v\(AboutWindowController.appVersionString)") {
                    model.onShowAbout?()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
            }

            Spacer()

            Button(L10n.t("关闭", "Close")) {
                model.onCancel?()
            }
            .keyboardShortcut(.cancelAction)

            Button {
                model.save()
            } label: {
                Text(L10n.t("保存设置", "Save"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(model.canSave ? Color(red: 0.620, green: 0.369, blue: 0.231) : Color.gray.opacity(0.4))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!model.canSave)
            .keyboardShortcut(.defaultAction)
        }
    }
}

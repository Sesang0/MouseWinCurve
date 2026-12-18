import SwiftUI
import AppKit
import Combine

enum AppTab: String, CaseIterable, Identifiable {
    case pointer = "포인터", advanced = "고급"
    var id: String { rawValue }
}

struct MainView: View {
    @State private var tab = AppTab.pointer
    let engine: MouseEngine
    let settings: AppSettings
    let mice: MouseCatalog
    let startup: LoginStartup
    let shortcuts: ShortcutCenter
    let openLeague: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            StatusHeader(engine: engine, mice: mice, shortcuts: shortcuts)
            PermissionBanner(engine: engine)
            Picker("", selection: $tab) {
                ForEach(AppTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 20).padding(.top, 14)
            Group {
                switch tab {
                case .pointer: PointerTab(settings: settings, mice: mice, engine: engine)
                case .advanced: AdvancedTab(settings: settings, startup: startup, shortcuts: shortcuts, openLeague: openLeague)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 680)
    }
}

// MARK: 상단 상태

struct StatusHeader: View {
    @ObservedObject var engine: MouseEngine
    @ObservedObject var mice: MouseCatalog
    @ObservedObject var shortcuts: ShortcutCenter

    private var title: String {
        switch engine.phase {
        case .off: return "꺼짐"
        case .running: return "적용 중"
        case .waitingForGame: return "게임 대기 중"
        case .suspended: return "잠금 해제 대기 중"
        }
    }
    private var color: Color {
        if engine.failed { return .red }
        switch engine.phase {
        case .off: return .secondary
        case .running: return .green
        default: return .orange
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle().fill(color).frame(width: 12, height: 12)
                Text(title).font(.title2.weight(.semibold)).lineLimit(1).layoutPriority(1)
                Spacer()
                Picker("사용할 마우스", selection: Binding(get: { mice.pinned ? mice.selected : 0 }, set: { mice.pick($0) })) {
                    Text(mice.selectedDevice.map { "자동: \($0.name)" } ?? "연결된 마우스 없음").tag(UInt64(0))
                    if !mice.devices.isEmpty { Divider() }
                    ForEach(mice.devices) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().frame(maxWidth: 210)
                .help("자동은 움직인 마우스를 선택합니다. 마우스를 직접 고르면 그 마우스에만 적용합니다.")
                Toggle("가속 적용", isOn: Binding(get: { engine.active }, set: { $0 ? engine.turnOn() : engine.turnOff() }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.large)
                    .help("단축키: \(shortcuts.shortcut.label)")
            }
            // 대기 이유나 오류가 있을 때만 보입니다.
            if !engine.message.isEmpty {
                Text(engine.message)
                    .foregroundStyle(engine.failed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct PermissionBanner: View {
    let engine: MouseEngine
    @State private var granted = MouseEngine.hasPermissions
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    var body: some View {
        Group {
            if !granted {
                VStack(alignment: .leading, spacing: 8) {
                    Label("권한이 필요합니다", systemImage: "exclamationmark.triangle.fill").font(.headline)
                    Text("손쉬운 사용과 입력 모니터링에서 MouseWinCurve를 허용한 뒤 앱을 다시 실행하세요. 이전 버전이 목록에 있다면 지우고 새로 추가하세요.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("권한 요청") { engine.requestPermissions() }
                        Button("손쉬운 사용 열기") { Self.open("Privacy_Accessibility") }
                        Button("입력 모니터링 열기") { Self.open("Privacy_ListenEvent") }
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 20).padding(.top, 14)
            }
        }
        .onReceive(timer) { _ in
            let now = MouseEngine.hasPermissions
            if now != granted { granted = now }
        }
    }
    static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}

// MARK: 포인터

struct PointerTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var mice: MouseCatalog
    @ObservedObject var engine: MouseEngine

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("포인터 속도")
                        Spacer()
                        if level != 0 { Button("기본값") { settings.pointerStep = 6 }.controlSize(.small) }
                        Text(level > 0 ? "+\(level)" : "\(level)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { Double(level) }, set: { settings.pointerStep = Int($0.rounded()) + 6 }), in: -5...5, step: 1)
                        .labelsHidden().accessibilityLabel("포인터 속도")
                    HStack { Text("-5"); Spacer(); Text("0"); Spacer(); Text("+5") }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Toggle("포인터 정확도 향상", isOn: $settings.enhance)
                Picker("윈도우 화면 배율", selection: $settings.windowsScale) {
                    ForEach([100, 125, 150, 175, 200], id: \.self) { Text("\($0)%").tag($0) }
                    Divider()
                    Text("맥과 같은 크기").tag(0)
                }
                .disabled(!settings.enhance)
            } header: { Text("윈도우와 같은 값으로 맞추세요") } footer: {
                Text("포인터 속도 0은 윈도우 슬라이더의 가운데(6번째 칸)입니다.")
            }
            Section {
                TextField("현재 DPI", text: $mice.currentInput, prompt: Text("예: 1600"))
                HStack {
                    TextField("목표 DPI", text: $mice.targetInput, prompt: Text("예: 800")).onSubmit { mice.applyTarget() }
                    Button("적용") { mice.applyTarget() }.disabled(!mice.canApplyTarget)
                    Button("해제") { mice.clearTarget() }.disabled(mice.target == 0)
                }
            } header: { Text("DPI 변환") } footer: { Text(dpiStatus) }
            .disabled(engine.active)
        }
    }

    /// 11단계를 가운데(6단계) 기준 -5~+5로 보여 줍니다.
    private var level: Int { settings.pointerStep - 6 }

    private var dpiStatus: String {
        if engine.active { return "DPI는 앱을 끈 상태에서 바꿀 수 있습니다." }
        if mice.currentIsInvalid { return "DPI는 1~57343 사이의 정수로 입력하세요." }
        if mice.target > 0, let r = mice.ratio { return "목표 \(mice.target) DPI로 변환합니다 (\(String(format: "%.2f", r))배)." }
        return "윈도우에서 쓰던 마우스와 DPI가 다를 때만 설정하세요. 같으면 비워 두면 됩니다."
    }
}

struct CurveChart: View {
    @ObservedObject var settings: AppSettings
    private let range = 60.0

    private func gain(_ counts: Double, _ b: WindowsBallistics) -> Double {
        settings.enhance ? b.gain(counts: counts) : WindowsSpeed.multiplier(sensitivity: WindowsSpeed.registryValue(settings.pointerStep), enhanced: false)
    }
    var body: some View {
        let b = WindowsBallistics(sensitivity: WindowsSpeed.registryValue(settings.pointerStep), dpi: settings.windowsDPI ?? 96)
        let top = max(1, gain(range, b) * 1.15)
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    Path { p in
                        for i in 0...2 {
                            let y = g.size.height * Double(i) / 2
                            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                        }
                    }.stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    Path { p in
                        for i in 0...240 {
                            let c = max(0.5, range * Double(i) / 240)
                            let point = CGPoint(x: g.size.width * Double(i) / 240, y: g.size.height * (1 - gain(c, b) / top))
                            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                        }
                    }.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    Text("\(top, specifier: "%.1f")배").font(.caption).foregroundStyle(.secondary).padding(.top, 3)
                }
            }
            HStack { Text("느린 이동"); Spacer(); Text("빠른 이동") }.font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(settings.enhance ? "빠르게 움직일수록 배율이 커지는 곡선" : "속도와 관계없이 일정한 배율")
    }
}

// MARK: 고급

struct AdvancedTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var startup: LoginStartup
    @ObservedObject var shortcuts: ShortcutCenter
    let openLeague: () -> Void
    @AppStorage("curveExpanded") private var curveExpanded = false

    var body: some View {
        Form {
            Section {
                Button { curveExpanded.toggle() } label: {
                    HStack {
                        Text("윈도우 가속 곡선")
                        Spacer()
                        Image(systemName: curveExpanded ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(curveExpanded ? "펼쳐짐" : "접힘")
                if curveExpanded { CurveChart(settings: settings).frame(height: 150).padding(.vertical, 6) }
            }
            Section {
                Toggle("로그인할 때 자동으로 열기", isOn: Binding(get: { startup.registered }, set: { startup.set($0) }))
                if startup.status == .requiresApproval {
                    Button("시스템 설정에서 승인하기") { startup.openSettings() }
                }
            } footer: {
                if let error = startup.errorMessage { Text(error).foregroundStyle(.red) }
            }
            Section {
                LabeledContent("켜기 / 끄기") {
                    HStack {
                        Button(shortcuts.recording ? "새 단축키를 누르세요" : shortcuts.shortcut.label) {
                            shortcuts.recording ? shortcuts.cancel() : shortcuts.startRecording()
                        }
                        .help("누른 뒤 원하는 키를 입력하세요. Esc를 누르면 취소됩니다.")
                        if shortcuts.shortcut != .standard && !shortcuts.recording {
                            Button("기본값") { shortcuts.reset() }
                        }
                    }
                }
            } header: { Text("단축키") } footer: {
                if let message = shortcuts.message { Text(message).foregroundStyle(.red) }
                else { Text(shortcuts.recording ? "Esc를 누르면 취소됩니다." : "단축키를 클릭해 바꿀 수 있습니다.") }
            }
            .onDisappear { shortcuts.cancel() }
            Section {
                LabeledContent("버전", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-")
            }
            Section {
                LabeledContent("리그 오브 레전드") {
                    Button("롤 설정 열기", action: openLeague).tint(.leagueGold)
                }
            }
        }
    }
}

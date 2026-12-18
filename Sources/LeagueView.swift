import SwiftUI
import AppKit

extension Color {
    /// 롤의 금색에 가까운 노랑.
    static let leagueGold = Color(red: 0.89, green: 0.70, blue: 0.26)
}

/// 별도 창으로 여는 리그 오브 레전드 설정.
struct LeagueView: View {
    @ObservedObject var league: LeagueProfile
    @ObservedObject var mice: MouseCatalog
    @ObservedObject var settings: AppSettings
    let engine: MouseEngine

    var body: some View {
        Form {
            Section {
                Toggle("윈도우 롤과 같은 감도 사용", isOn: $league.enabled)
                if league.enabled {
                    SpeedControl(league: league)
                    Toggle("포인터 정확도 향상", isOn: $league.enhance)
                    if league.enhance { LabeledContent("포인터 속도 (포인터 탭)", value: pointerLevel) }
                    Picker("윈도우 해상도", selection: $league.windowsWidth) {
                        ForEach(LeagueProfile.resolutions, id: \.width) { Text(verbatim: "\($0.width) × \($0.height)").tag($0.width) }
                    }
                    Picker("윈도우 화면 배율", selection: $league.windowsScale) {
                        ForEach(LeagueProfile.scales, id: \.self) { Text("\($0)%").tag($0) }
                    }
                    HStack {
                        TextField("목표 DPI", text: $league.dpiInput, prompt: Text("변환 안 함")).onSubmit { apply() }
                        Button("적용") { apply() }.disabled(!canApply)
                        Button("해제") { league.clearDPI() }.disabled(league.targetDPI == 0)
                    }
                }
            } header: { Text("감도").foregroundStyle(Color.leagueGold) } footer: {
                Text(league.enabled ? footer : "끄면 평소 포인터 설정을 게임에서도 그대로 씁니다.")
            }
            AreaSection(league: league, settings: settings, engine: engine)
        }
        .formStyle(.grouped)
        .tint(.leagueGold)
        .frame(width: 460, height: 690)
    }
    private var pointerLevel: String {
        let level = settings.pointerStep - 6
        return level > 0 ? "+\(level)" : "\(level)"
    }
    private var canApply: Bool { league.requestedDPI.map { DPIConversion.ratio(current: mice.current, target: $0) != nil } ?? false }
    private func apply() { if canApply { league.applyDPI() } }
    private var footer: String {
        if league.targetDPI > 0 { return "게임 중 목표 \(league.targetDPI) DPI로 변환합니다." }
        return !league.dpiInput.isEmpty && mice.current == nil ? "목표 DPI를 쓰려면 ‘포인터’ 탭에서 현재 DPI를 먼저 입력하세요." : "윈도우에서 롤을 하던 값과 똑같이 맞추세요. 맥 롤의 마우스 속도는 50으로 둡니다."
    }
}

/// 게임 중에는 항상 게임 창으로 제한하고, 게임 밖의 동작만 고릅니다.
private struct AreaSection: View {
    private enum Outside: Hashable { case free, region, off }

    @ObservedObject var league: LeagueProfile
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: MouseEngine
    @State private var displays: [(id: CGDirectDisplayID, name: String, size: CGSize)] = []

    private var outside: Binding<Outside> {
        Binding(get: { settings.unrestricted ? .free : league.onlyInGame ? .off : .region }, set: { next in
            if next == .region { reload() }
            league.onlyInGame = next == .off
            settings.unrestricted = next == .free
        })
    }

    var body: some View {
        Section {
            LabeledContent("게임 중", value: "게임 창 안으로 제한")
            Picker("게임 밖", selection: outside) {
                Text("제한 없이 가속 적용").tag(Outside.free)
                Text("화면 가운데 영역으로 제한").tag(Outside.region)
                Text("적용 안 함").tag(Outside.off)
            }
            if outside.wrappedValue == .region {
                Group {
                    Picker("디스플레이", selection: $settings.display) {
                        ForEach(displays, id: \.id) { Text("\($0.name) (\(Int($0.size.width)) × \(Int($0.size.height)))").tag($0.id) }
                    }
                    TextField("너비 (pt)", text: $settings.width)
                    TextField("높이 (pt)", text: $settings.height)
                    Button("화면 전체 크기로 채우기") { fill() }
                }
                .disabled(engine.active)
            }
        } header: { Text("이동 범위").foregroundStyle(Color.leagueGold) } footer: {
            Text(outside.wrappedValue == .region && engine.active ? "영역 크기는 앱을 끈 상태에서 바꿀 수 있습니다." : "게임은 창 모드만 지원합니다.")
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in reload() }
    }
    private func reload() {
        displays = NSScreen.screens.compactMap { s in
            MouseEngine.displayID(s).map { ($0, s.localizedName, CGDisplayBounds($0).size) }
        }
        if !displays.contains(where: { $0.id == settings.display }), let first = displays.first { settings.display = first.id }
        if settings.width.isEmpty || settings.height.isEmpty { fill() }
    }
    private func fill() {
        guard let d = displays.first(where: { $0.id == settings.display }) else { return }
        settings.width = String(Int(d.size.width)); settings.height = String(Int(d.size.height))
    }
}

private struct SpeedControl: View {
    @ObservedObject var league: LeagueProfile
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("인게임 마우스 속도")
                Spacer()
                if league.speed != 50 { Button("기본값") { league.speed = 50 }.controlSize(.small) }
                TextField("", text: $text)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing).monospacedDigit()
                    .frame(width: 56).focused($focused)
                    .onSubmit { commit() }
                    .accessibilityLabel("인게임 마우스 속도 숫자 입력")
                    .help("0~100 사이의 숫자를 입력하고 Return을 누르세요. 5 단위로 맞춰집니다.")
            }
            Slider(value: Binding(get: { Double(league.speed) }, set: { league.speed = LeagueGame.snapped(Int($0.rounded())) }), in: 0...100)
                .labelsHidden().tint(.leagueGold).accessibilityLabel("인게임 마우스 속도")
            HStack { Text("0"); Spacer(); Text("50"); Spacer(); Text("100") }.font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { text = String(league.speed) }
        .onChange(of: league.speed) { text = String($0) }
        .onChange(of: focused) { if !$0 { commit() } }
    }
    /// 5 단위와 0~100 범위로 맞추고, 숫자가 아니면 이전 값으로 되돌립니다.
    private func commit() {
        if let v = Int(text.trimmingCharacters(in: .whitespaces)) {
            let next = LeagueGame.snapped(v)
            if next != league.speed { league.speed = next }
        }
        text = String(league.speed)
    }
}

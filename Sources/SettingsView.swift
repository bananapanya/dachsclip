import AppKit
import SwiftUI

struct SettingsView: View {
    static let size = CGSize(width:500,height:620)
    @ObservedObject var model: ClipModel
    /// Opened to see an update, which is the last section.
    var updates = false
    @LocalState private var login = LoginItem.on
    @LocalState private var loginNote = LoginItem.note
    @LocalState private var clearing = false
    @LocalState private var keyRefusal = ""

    private func app(_ bundle: String) -> (String,NSImage?) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else { return (bundle,nil) }
        return (FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:""),Pictures.shared.icon(bundle))
    }
    /// Only installed apps are listed. The others still count.
    private var installed: [String] { model.prefs.excluded.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) != nil } }

    var body: some View {
        ScrollViewReader { reader in
            form.onAppear { if updates { DispatchQueue.main.async { reader.scrollTo(UpdateSection.end,anchor:.bottom) } } }
        }
        .frame(width:Self.size.width,height:Self.size.height)
        .alert("고정하지 않은 기록을 모두 지울까요?",isPresented:$clearing) {
            Button("지우기",role:.destructive) { model.clear() }
            Button("취소",role:.cancel) {}
        } message: { Text("되돌리지 못합니다.") }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in login = LoginItem.on; loginNote = LoginItem.note }
    }
    private var form: some View {
        Form {
            Section("열기") {
                LabeledContent("단축키") {
                    HStack(spacing:8) {
                        KeyField(key:$model.prefs.key,refused:{ keyRefusal = $0 },waits:{ keyRefusal = ""; model.choosingKey($0) })
                            .frame(width:130,height:24)
                        Button("기본값") { keyRefusal = ""; model.prefs.key = .standard }.disabled(model.prefs.key == .standard)
                    }
                }
                note(!keyRefusal.isEmpty ? keyRefusal : !model.keyNote.isEmpty ? model.keyNote
                     : "눌러서 원하는 키로 바꿉니다. ⌫로 끄고 esc로 취소합니다. 기본값은 \(Shortcut.standard.label)입니다.")
                Toggle("로그인 시 자동 실행",isOn:Binding(get:{ login },set:{ loginNote = LoginItem.set($0); login = LoginItem.on }))
                if !loginNote.isEmpty { note(loginNote) }
            }
            Section("화면") {
                Picker("모양",selection:$model.prefs.look) { ForEach(Look.allCases,id:\.self) { Text($0.name).tag($0) } }
            }
            Section("붙여넣기") {
                Toggle("고르면 바로 붙여넣기",isOn:$model.prefs.paste)
                if model.prefs.paste && !model.access {
                    HStack {
                        note(ControlPermission.current.steps)
                        Spacer()
                        Button("설정 열기") { ControlPermission.request() }
                    }
                } else if model.prefs.paste && model.limited {
                    HStack {
                        note("고른 앱에만 붙여넣습니다. 앱을 더하려면 시스템 설정의 ‘\(ControlPermission.current.name)’에서 DachsClip 옆 ⓘ를 누르세요.")
                        Spacer()
                        Button("설정 열기") { ControlPermission.request() }
                    }
                }
            }
            Section("보관") {
                Picker("기간",selection:$model.prefs.days) {
                    Text("하루").tag(1); Text("7일").tag(7); Text("30일").tag(30); Text("1년").tag(365); Text("계속").tag(0)
                }
                Picker("최대 용량",selection:$model.prefs.megabytes) {
                    Text("256MB").tag(256); Text("1GB").tag(1024); Text("5GB").tag(5120); Text("제한 없음").tag(0)
                }
                note("지금 \(model.history.clips.count.formatted())개, \(Int64(model.history.bytes).formatted(.byteCount(style:.file))). 고정한 항목은 기간과 용량에 상관없이 남습니다.")
                Button("고정하지 않은 기록 모두 지우기…",role:.destructive) { clearing = true }
            }
            Section("이미지") {
                Toggle("이미지 속 글자도 검색",isOn:$model.prefs.readImages)
                note("이 Mac에서만 읽습니다.")
            }
            Section("기록하지 않을 앱") {
                ForEach(installed,id:\.self) { bundle in
                    HStack {
                        if let icon = app(bundle).1 { Image(nsImage:icon).resizable().frame(width:18,height:18) }
                        Text(app(bundle).0)
                        Spacer()
                        Button("빼기") { model.prefs.excluded.removeAll { $0 == bundle } }
                    }
                }
                Button("앱 추가…",action:choose)
                note("1Password, Bitwarden 같은 암호 앱은 설치하면 바로 제외합니다. 암호라고 표시된 복사도 남기지 않습니다.")
            }
            UpdateSection(updater:model.updater,automatic:$model.prefs.autoUpdate)
        }.formStyle(.grouped)
    }
    private func note(_ text: String) -> some View { SettingsNote(text:text) }
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.prompt = "추가"
        guard panel.runModal() == .OK else { return }
        for bundle in panel.urls.compactMap({ Bundle(url:$0)?.bundleIdentifier }) where !model.prefs.excluded.contains(bundle) { model.prefs.excluded.append(bundle) }
    }
}

struct SettingsNote: View {
    let text: String
    var body: some View { Text(text).font(.system(size:11)).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true) }
}

struct UpdateSection: View {
    static let end = "updates"
    @ObservedObject var updater: ClipUpdater
    @Binding var automatic: Bool
    var body: some View {
        Section("업데이트") {
            Toggle("업데이트 자동 확인",isOn:$automatic).disabled(updater.blocked != nil)
            SettingsNote(text:"하루 한 번 GitHub에서 확인합니다. 새 버전은 Mac을 5분 넘게 쓰지 않을 때 설치하고 DachsClip을 다시 엽니다. 복사한 기록은 보내지 않습니다.")
            HStack {
                Button("지금 확인") { updater.check() }.disabled(updater.checking || updater.staged || updater.installing)
                if let version = updater.available {
                    Button("\(version) 설치 후 재시작",action:updater.update).disabled(updater.checking || updater.blocked != nil)
                }
                if updater.staged {
                    Button("설치 후 재시작",action:updater.update).disabled(updater.installing)
                    Button("취소",action:updater.cancel).disabled(updater.installing)
                }
            }
            if let reason = updater.blocked { SettingsNote(text:reason) }
            if let failure = updater.lastFailure { Text(failure).lineLimit(3).foregroundStyle(Color.orange) }
            Text("현재 버전 " + UpdatePackage.current + (updater.summary.isEmpty ? "" : " · " + updater.summary)).lineLimit(3).foregroundStyle(Color.muted).id(Self.end)
        }
    }
}

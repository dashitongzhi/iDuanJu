import SwiftUI

struct HGAccountSyncView: View {
    private let account = HGAccountSync.shared
    @State private var confirmWrites = false
    @State private var confirmSignOut = false

    var body: some View {
        Form {
            if account.active {
                Section("红果账号") {
                    LabeledContent("已登录", value: account.name ?? "红果用户")
                    if let last = account.state.lastSync {
                        LabeledContent("上次读取", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    if account.pending > 0 {
                        LabeledContent("待写回", value: "\(account.pending) 项")
                    }
                    if account.syncing {
                        ProgressView("正在同步…")
                    } else {
                        Button("立即同步") { account.refresh() }
                    }
                }
                Section {
                    Toggle("写回红果云端", isOn: Binding(get: { account.state.writes }, set: { enabled in
                        if enabled { confirmWrites = true } else { account.setWrites(false) }
                    }))
                    .disabled(account.syncing || account.state.lastSync == nil)
                } footer: {
                    Text("开启后，登录期间新增的红果收藏和观看进度会上传到同一账号。退出账号后会恢复显示原来的本机记录。")
                }
                Section {
                    Button("退出红果账号", role: .destructive) { confirmSignOut = true }
                }
            } else {
                Section("连接账号") {
                    if let challenge = account.challenge, let image = UIImage(data: challenge.png) {
                        VStack(spacing: 12) {
                            Image(uiImage: image)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 200, height: 200)
                                .accessibilityLabel("红果登录二维码")
                            Text("用另一台设备上的官方红果 App 扫码，并确认登录。")
                                .font(.callout)
                        }
                        .frame(maxWidth: .infinity)
                        Button("取消登录", role: .cancel) { account.cancelLogin() }
                    } else if account.signingIn {
                        ProgressView("正在连接红果…")
                        Button("取消登录", role: .cancel) { account.cancelLogin() }
                    } else {
                        Button("获取红果登录二维码") { account.startLogin() }
                    }
                }
                Section {
                    Text("使用与电脑版相同的红果账号。首次连接先读取云端收藏与观看记录。")
                        .foregroundStyle(.secondary)
                }
            }

            if let error = account.error {
                Section("同步提示") { Text(error).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("红果账号同步")
        .navigationBarTitleDisplayMode(.inline)
        .task { account.refreshIfDue() }
        .onDisappear { account.cancelLogin() }
        .confirmationDialog("开启红果云端写回？", isPresented: $confirmWrites, titleVisibility: .visible) {
            Button("开启写回") { account.setWrites(true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前账号下的待写回记录与以后产生的收藏、观看进度，会同步到红果账号。")
        }
        .confirmationDialog("退出红果账号？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出账号", role: .destructive) { account.signOut() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("待写回记录保留在本机，下次登录同一账号可以继续同步。")
        }
    }
}

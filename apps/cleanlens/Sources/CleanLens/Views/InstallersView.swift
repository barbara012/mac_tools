import AppKit
import SwiftUI

struct InstallersView: View {
    @EnvironmentObject private var state: AppState
    @State private var showConfirm = false

    private var selectedFiles: [LargeFileItem] {
        state.installerFiles.filter { $0.isSelected }
    }

    private var selectedBytes: Int64 {
        selectedFiles.reduce(0) { $0 + $1.sizeBytes }
    }

    private var totalBytes: Int64 {
        state.installerFiles.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("旧安装包与压缩包")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Button("全选") {
                    SoundCue.playTick()
                    for idx in state.installerFiles.indices { state.installerFiles[idx].isSelected = true }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.11)))
                .disabled(state.installerFiles.isEmpty)

                Button("取消") {
                    for idx in state.installerFiles.indices { state.installerFiles[idx].isSelected = false }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .disabled(selectedFiles.isEmpty)

                Button {
                    SoundCue.playTick()
                    state.scanInstallersNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.11)))
                }
                .buttonStyle(.plain)
                .disabled(state.isScanningInstallers)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 14)

            if state.isScanningInstallers {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large).tint(.orange)
                    Text("正在扫描下载目录与桌面...")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.installerFiles.isEmpty {
                ContentUnavailableView(
                    "下载目录与桌面非常整洁",
                    systemImage: "checkmark.seal.fill",
                    description: Text("没有发现超过 1 MB 的残留安装包或压缩包。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(state.installerFiles.enumerated()), id: \.element.id) { idx, file in
                            HStack(spacing: 12) {
                                CircularCheckButton(isChecked: file.isSelected, accent: Color(red: 1.0, green: 0.60, blue: 0.20)) {
                                    if let i = state.installerFiles.firstIndex(where: { $0.id == file.id }) {
                                        state.installerFiles[i].isSelected.toggle()
                                    }
                                }

                                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                                    .resizable()
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(file.name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(file.url.pathExtension.uppercased())
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Color.orange.opacity(0.22)))
                                            .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.28))
                                    }
                                    Text(file.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.52))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                Text(ByteFmt.relativeDate(file.modifiedDate))
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.52))
                                    .frame(width: 72, alignment: .trailing)

                                Text(ByteFmt.string(file.sizeBytes))
                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .frame(width: 82, alignment: .trailing)

                                Button {
                                    state.revealInFinder(file.url)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.68))
                                        .frame(width: 26, height: 26)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(file.isSelected ? Color.white.opacity(0.07) : Color.clear)

                            if idx < state.installerFiles.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.055))
                                    .frame(height: 0.5)
                                    .padding(.leading, 56)
                                    .padding(.trailing, 16)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.16))
                    )
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
                }
            }

            HStack {
                Text("共 \(state.installerFiles.count) 个（\(ByteFmt.string(totalBytes))） · 已选 \(selectedFiles.count) 个（\(ByteFmt.string(selectedBytes))）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Spacer()
                Button {
                    SoundCue.playTick()
                    showConfirm = true
                } label: {
                    Label("清理已选安装包", systemImage: state.deletionMode.icon)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 1.0, green: 0.60, blue: 0.22), Color(red: 0.94, green: 0.34, blue: 0.34)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                        .opacity(selectedFiles.isEmpty || state.isCleaning ? 0.42 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(selectedFiles.isEmpty || state.isCleaning)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 13)
            .background(Color.black.opacity(0.28))
        }
        .onAppear {
            if !state.hasScannedInstallers && !state.isScanningInstallers {
                state.scanInstallersNow()
            }
        }
        .alert("确认清理已选安装包？", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button(state.deletionMode.shortLabel, role: .destructive) {
                state.cleanSelectedLargeFiles(fromInstallers: true)
            }
        } message: {
            Text("将处理 \(selectedFiles.count) 个文件，预计释放 \(ByteFmt.string(selectedBytes))。\n方式：\(state.deletionMode.rawValue)")
        }
    }
}

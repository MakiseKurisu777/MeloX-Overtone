import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerStore.self) private var player

    @AppStorage("claria.widgetSharing") private var widgetSharing = true
    @State private var searchText = ""
    @State private var showsResetConfirmation = false
    @State private var isResettingSettings = false

    private var visibleSections: [SettingsCatalogSection] {
        SettingsCatalog.filteredSections(matching: searchText)
    }

    private var showsAccount: Bool {
        SettingsCatalog.matchesAccount(searchText)
    }

    private var showsReset: Bool {
        SettingsCatalog.matchesReset(searchText)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                #if CLARIA_PAD18
                if searchText.isEmpty || "性能诊断 日志 监测 帧率 导出 ZIP".localizedCaseInsensitiveContains(searchText) {
                    NavigationLink { PadDiagnosticsView() } label: {
                        HStack {
                            Label("性能诊断与日志",systemImage:"waveform.path.ecg")
                            Spacer()
                            Image(systemName:"chevron.right").foregroundStyle(.secondary)
                        }.padding().background(Color(uiColor:.secondarySystemGroupedBackground),in:.rect(cornerRadius:14))
                    }
                }
                #endif
                settingsContent
                if searchText.isEmpty || "小组件 锁屏 桌面".contains(searchText) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("桌面与锁屏小组件", systemImage: "rectangle.grid.2x2.fill", isOn: $widgetSharing)
                        Text(MusicWidgetGroup.selected == nil
                             ? "未取得共享容器，请检查应用与扩展的签名。"
                             : "共享当前歌曲、缩略图、歌词片段、待播列表和下载摘要。同一共享组的其他应用也可能读到这些内容。关闭后清除快照。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.padding().background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: PadStyle.widgetCard))
                }
            }
            #if CLARIA_PAD18
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            #endif
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 88)
        }
        .background(
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()
        )
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("ui.app.name")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "ui.settings.search.prompt")
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                SettingsHomeToolbarTitle()
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("ui.common.close")
                .accessibilityHint("ui.settings.close.hint")
                .tint(.primary)
            }
        }
        .navigationDestination(for: SettingsRoute.self) { route in
            destination(for: route)
                .toolbar(.visible, for: .navigationBar)
        }
        .confirmationDialog(
            "ui.settings.reset.confirmation.title",
            isPresented: $showsResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("ui.settings.reset.action", role: .destructive) {
                resetPlayerSettings()
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: {
            Text(
                AppFeatureAvailability.downloads
                    ? L10n.string("ui.settings.reset.message.downloads")
                    : L10n.string("ui.settings.reset.message")
            )
        }
    }

    @ViewBuilder
    private var settingsContent: some View {
        Group {
            if showsAccount {
                SettingsAccountSection()
            }

            ForEach(visibleSections) { section in
                SettingsHomeSectionCard(section: section)
            }

            if showsReset {
                SettingsHomeResetCard(
                    isResetting: isResettingSettings
                ) {
                    showsResetConfirmation = true
                }
            }

            if !showsAccount && visibleSections.isEmpty && !showsReset {
                ContentUnavailableView(
                    "ui.settings.search.empty.title",
                    systemImage: "magnifyingglass",
                    description: Text("ui.settings.search.empty.description")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            }
        }
    }

    @ViewBuilder
    private func destination(
        for route: SettingsRoute
    ) -> some View {
        switch route {
        case .recognition:
            SongRecognitionView()
        case .privateMessages:
            NeteasePrivateMessagesView()
        case .playback:
            PlaybackSettingsView()
        case .bluetoothDeviceMappings:
            BluetoothDeviceMappingsView()
        case .playerAppearance:
            PlayerAppearanceSettingsView()
        case .lyrics:
            LyricsSettingsView()
        case .systemPlayback:
            SystemPlaybackSettingsView()
        case .general:
            GeneralSettingsView()
        case .contentFeatures:
            ContentFeatureSettingsView()
        case .content:
            ContentSettingsView()
        case .appearance:
            ClariaAppearanceSettings()
        case .libraryLayout:
            LibraryLayoutSettingsView()
        case .homeLayout:
            HomeLayoutSettingsView()
        case .storage:
            StorageManagementView()
        case .skylineLyrics:
            SkylineLyricsSettingsView()
        case .floatingLyrics:
            FloatingLyricsSettingsView()
        case .developer:
            DeveloperSettingsView()
        case .about:
            AboutView()
        }
    }

    private func resetPlayerSettings() {
        guard !isResettingSettings else { return }
        isResettingSettings = true

        Task { @MainActor in
            await PlayerSettingsResetter.reset(
                settings: settings,
                player: player
            )
            isResettingSettings = false
        }
    }
}

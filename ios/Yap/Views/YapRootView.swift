import SwiftUI
import YapCore

struct YapRootView: View {
    @EnvironmentObject private var model: YapAppModel
    @State private var isShowingOnboarding = false

    var body: some View { YapRootTabs(chats: model.chats, isShowingOnboarding: $isShowingOnboarding) }
}

private struct YapRootTabs: View {
    @EnvironmentObject private var model: YapAppModel
    /// How many chats have something new.
    @ObservedObject var chats: YapChatsModel
    @Binding var isShowingOnboarding: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// "Yap is now alo", for somebody who had Yap.
    @State private var isShowingRenameNotice = false

    var body: some View {
        // Five tabs. Meetings first: it is where Yap opens. Dictation is the second half of
        // that tab, and the keyboard's page is in Settings, where its sandbox can
        // take the whole screen.
        TabView(selection: $model.selectedTab) {
            MeetingsTabView()
                .tint(YapTheme.control)
                .environment(\.yapIsTabShown, model.selectedTab == .meetings)
                .tabItem {
                    Label("Meetings", systemImage: "person.2.wave.2")
                }
                .tag(YapTab.meetings)

            AmbientTabView()
                .tint(YapTheme.control)
                .environment(\.yapIsTabShown, model.selectedTab == .ambient)
                .tabItem {
                    Label("Ambient", systemImage: "waveform")
                }
                .tag(YapTab.ambient)

            // Makima is there for everybody, so the tab is too.
            YapChatsTabView(chats: chats)
                .tint(YapTheme.control)
                .environment(\.yapIsTabShown, model.selectedTab == .chats)
                .tabItem {
                    Label("Chats", systemImage: "bubble.left.and.bubble.right")
                }
                .badge(chats.unreadChats)
                .tag(YapTab.chats)

            VibesTabView()
                .tint(YapTheme.control)
                .environment(\.yapIsTabShown, model.selectedTab == .vibes)
                .tabItem {
                    Label("Vibes", systemImage: "sparkles")
                }
                .tag(YapTab.vibes)

            SettingsTabView()
                .tint(YapTheme.control)
                .environment(\.yapIsTabShown, model.selectedTab == .settings)
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .tag(YapTab.settings)
        }
        // Photos deleted in the viewer or the grid, over whichever page is there after it.
        // Clear of the keys on Ambient, which are over the tab bar.
        .overlay(alignment: .bottom) { YapUndoDeletionPill().padding(.bottom, model.selectedTab == .ambient ? 176 : 64) }
        .overlay(alignment: .top) {
            if isShowingRenameNotice {
                YapRenameNoticeView { isShowingRenameNotice = false }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: isShowingRenameNotice)
        .onChange(of: model.settings.privacyLockEnabled) { _, isOn in
            // It waits for the lock, and goes when the lock comes on.
            if isOn { isShowingRenameNotice = false } else { showRenameNoticeIfDue() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { showRenameNoticeIfDue() }
        }
        // What the Meetings and Ambient tabs list, built once for both.
        .environmentObject(model.library)
        // iOS 18 translates only for a view that is on screen.
        .background { YapTranslationHostView() }
        // The tab bar is the one place the brand orange shows as a tint: it marks the
        // selected tab. Each tab's content is tinted neutral above.
        .tint(YapTheme.accent)
        .toggleStyle(YapSwitchStyle())
        .fullScreenCover(isPresented: Binding(
            get: { model.quickDictate != nil },
            set: { presented in
                if !presented {
                    model.dismissQuickDictate()
                }
            }
        )) {
            QuickDictateView()
                .environmentObject(model)
                .environmentObject(model.sync)
                .tint(YapTheme.control)
                .toggleStyle(YapSwitchStyle())
        }
        // The setup guide, until it has been answered: finished, or left with Skip. That
        // takes in someone who was already using Yap when the guide arrived, and has never
        // been through it. Skip is how they say they don't need it, and it is not shown
        // at launch again.
        //
        // "Auto-Start on App Open" waits for the guide: it is asked once the guide is off
        // the screen, finished or skipped, and not before. Someone who updates with the
        // switch on gets the guide first and Ambient Listening after it. Asking is safe to
        // repeat: it starts nothing that is already on, and only once per launch.
        .fullScreenCover(isPresented: $isShowingOnboarding, onDismiss: {
            model.startAmbientAtLaunchIfAsked()
            showRenameNoticeIfDue()
        }) {
            OnboardingFlowView()
                .environmentObject(model)
                .environmentObject(model.sync)
        }
        .task {
            // Who the user is, for the face at the top of Meetings and Chats: read once, and never under the lock.
            model.loadYapperOnce()
            // Before the guide, which leaves something behind on a new iPhone as well.
            model.store.settleRenameNotice()
            if model.store.shouldPresentOnboardingAtLaunch() {
                isShowingOnboarding = true
            } else {
                model.startAmbientAtLaunchIfAsked()
                showRenameNoticeIfDue()
            }
        }
        // The setup of a Yapper ID, from whichever page asked for it.
        .sheet(isPresented: $model.isSettingUpYapperID, onDismiss: {
            // A card that was picked there is taken in once the sheet is gone: it asks on a sheet of its own.
            let then = model.afterYapperSetup
            model.afterYapperSetup = nil
            then?()
        }) {
            YapYapperSetupView(yapper: model.yapper, autoSync: model.yapperSync)
                .environmentObject(model)
                .environmentObject(model.sync)
        }
        // Somebody new, from a link or a file: asked about once, over whichever page is there.
        .modifier(YapYapperQuestionHost(yapper: model.yapper))
        // Quick Sort, from People & Voices, a meeting or the reminder.
        .modifier(YapQuickSortHost(people: model.people))
        // Yap's camera, wherever it was asked for.
        .modifier(YapCameraCaptureHost())
        // Silent Lip-Reading, from Dictation or asked for by Yap Keyboard.
        .modifier(YapLipReadingHost())
        // "Keep this?", for a nod. Only with Nod to Keep on and AirPods in.
        .modifier(YapNodToKeepHost())
        // "Send in a Chat", from Ambient or a meeting.
        .modifier(YapChatShareHost(chats: chats))
        // A contact nearby asks this person to a meeting.
        .modifier(YapMeetingInvitationHost(session: model.spaces.table.session, chats: chats, spaces: model.spaces))
        // The search of everything, from the top of a tab or Command-K.
        .modifier(YapGlobalSearchHost())
    }

    private func showRenameNoticeIfDue() {
        guard !isShowingOnboarding, scenePhase == .active, !isShowingRenameNotice, model.store.takeRenameNotice() else { return }
        isShowingRenameNotice = true
    }
}

/// "Yap is now alo", across the top, until it is closed. It names nothing of the user's.
private struct YapRenameNoticeView: View {
    let onDismiss: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        HStack(alignment: .center, spacing: 12) {
            YapAppIconView()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(YapRenameNotice.title)
                    .font(.headline)
                Text(YapRenameNotice.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("rename_notice_dismiss")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
        .overlay(shape.strokeBorder(YapTheme.border.opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rename_notice")
    }
}

/// The one primary action on a screen: a full-width capsule in the label color, so it reads
/// as the main button in Light and Dark without a colored fill.
struct YapPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Color(uiColor: .label), in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
            .contentShape(Capsule())
    }
}

/// A secondary action beside it: the same capsule in a quiet system fill.
struct YapSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(YapTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Color(uiColor: .secondarySystemFill), in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

/// A list-row label whose symbol stays neutral, so the accent color is left for things you can tap.
struct YapRowLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
        }
    }
}

/// Switches keep the system green instead of picking up the app tint.
struct YapSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) {
            configuration.label
        }
        .toggleStyle(.switch)
        .tint(YapTheme.success)
    }
}

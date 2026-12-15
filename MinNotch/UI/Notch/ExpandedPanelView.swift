import SwiftUI

/// Contents of the open panel.
///
/// The panel is anchored to the top of the display, so its first band of pixels sits behind
/// the camera housing. Nothing readable can go there. The layout reserves that band as a top
/// strip exactly the height of the cutout and puts its controls in the flanks either side,
/// which are real screen. Everything else starts below the cutout, where it is visible.
///
/// Adding a V2 widget means adding a case to `NotchTab`, registering it in
/// `NotchWidgetRegistry`, and adding one branch here.
struct ExpandedPanelView: View {
    @Environment(\.notchStyle) private var theme
    @Bindable var viewModel: NotchViewModel

    @Environment(AppEnvironment.self) private var environment
    @Environment(SettingsStore.self) private var settings

    private var geometry: NotchGeometry { viewModel.geometry }

    /// Height of the band that has to stay clear of readable content.
    ///
    /// A little taller than the cutout, so the top bar's icons, centred in it, sit lower than
    /// the housing's rounded bottom corners. Exactly the cutout's height, the icons beside it
    /// read as clipped by the notch (the user, 2026-10-08).
    static func topStripHeight(for geometry: NotchGeometry) -> CGFloat {
        geometry.collapsedSize.height + topStripDrop
    }

    /// How much taller than the cutout the top strip is: the icons sit half of this lower.
    static let topStripDrop: CGFloat = 8

    var body: some View {
        VStack(spacing: 0) {
            // The Answers tab has no top bar; the band behind the housing stays, empty, and a
            // `Spacer` so clicks there still reach the desktop.
            if viewModel.showsTopStrip {
                topStrip
            } else {
                Spacer(minLength: 0).frame(height: Self.topStripHeight(for: geometry))
            }

            // A new tab and the panel's new height arrive together, on the surface's spring. The
            // old tab goes quickly rather than on that spring: left to fade for the half second
            // the box takes, its text lay over the new tab's.
            widget
                .id(viewModel.selectedTab)
                .transition(Self.tabChange)
                .padding(.top, theme.moduleGap / 2)
                .padding(.horizontal, Metrics.notchPanelPadding + Metrics.notchShoulderRadius)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .environment(\.notchContentScale, Self.contentScale(panelWidth: viewModel.expandedPanelWidth))
        .coordinateSpace(.named(NotchMenu.space))
        .overlay { NotchMenuOverlay(viewModel: viewModel) }
        .onChange(of: viewModel.selectedTab) { viewModel.menu = nil }
    }

    /// Text and controls scale with the panel: a narrow panel (Settings > Appearance > Panel
    /// Size) at full size crowded them, and a wide one left them small. 560 points, the old
    /// default width, is full size.
    static func contentScale(panelWidth: CGFloat) -> CGFloat {
        min(max(panelWidth / 560, 0.85), 1.1)
    }

    private static let tabChange = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.04)),
        removal: .opacity.animation(.easeOut(duration: 0.08))
    )

    @ViewBuilder
    private var widget: some View {
        switch viewModel.selectedTab {
        case .media:
            NowPlayingCardView(viewModel: viewModel)
        case .calendar:
            CalendarWidgetView(viewModel: viewModel)
        case .system:
            SystemWidgetView()
        case .shelf, .links:
            ShelfTabView()
        case .clipboard:
            ClipboardWidgetView(viewModel: viewModel)
        case .timer:
            TimerWidgetView(viewModel: viewModel)
        case .weather:
            WeatherWidgetView()
        case .notes:
            NotesWidgetView(viewModel: viewModel)
        case .answers:
            StudyNotesView()
        }
    }

    // MARK: Top strip

    /// Where each item goes this time, from the user's arrangement and the room available.
    private var topStripLayout: TopStripLayout {
        viewModel.topStripLayout(battery: environment.battery.status)
    }

    /// Items either side of the cutout, as arranged in Settings > Layout > Top Bar.
    ///
    /// The middle is a fixed-width spacer the exact width of the notch. Because the panel is
    /// centred on the cutout, that spacer lands precisely over it, and a `Spacer` does not
    /// hit-test, so clicks in the dead zone fall through rather than being swallowed. Nothing
    /// is ever placed there: an item that does not fit on its side moves to the other side
    /// instead, which is what keeps a seventh tab from hiding behind the camera housing.
    private var topStrip: some View {
        let layout = topStripLayout

        return HStack(spacing: 0) {
            HStack(spacing: TopStripLayout.itemSpacing) {
                ForEach(layout.leading) { item in
                    view(for: item, buttonWidth: layout.buttonWidth)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, TopStripLayout.outerInset)
            .padding(.trailing, TopStripLayout.cutoutClearance)

            Spacer(minLength: 0)
                .frame(width: geometry.collapsedSize.width)

            HStack(spacing: TopStripLayout.itemSpacing) {
                ForEach(layout.trailing) { item in
                    view(for: item, buttonWidth: layout.buttonWidth)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, TopStripLayout.cutoutClearance)
            .padding(.trailing, TopStripLayout.outerInset)
        }
        .frame(height: Self.topStripHeight(for: geometry))
        .animation(Motion.hover, value: viewModel.selectedTab)
        .animation(Motion.content, value: layout)
    }

    @ViewBuilder
    private func view(for item: TopStripItem, buttonWidth: CGFloat) -> some View {
        if let tab = item.tab {
            NotchIconButton(
                systemImage: tab.symbolName,
                help: tab.title,
                accent: theme.accentColor(settings.appearance.resolvedAccent),
                isActive: viewModel.selectedTab == tab,
                width: buttonWidth
            ) {
                viewModel.selectedTab = tab
            }
            .accessibilityAddTraits(viewModel.selectedTab == tab ? [.isSelected] : [])
        } else if item == .settings {
            NotchIconButton(
                systemImage: "gearshape",
                help: "MiniNotch Settings",
                accent: theme.accentColor(settings.appearance.resolvedAccent),
                width: buttonWidth
            ) {
                environment.openSettings()
                viewModel.collapse()
            }
        } else if item == .battery {
            battery
        } else if item == .keepOpen {
            NotchIconButton(
                systemImage: viewModel.isKeptOpen ? "pin.fill" : "pin",
                help: viewModel.isKeptOpen ? "Let the notch close again" : "Keep the notch open",
                accent: theme.accentColor(settings.appearance.resolvedAccent),
                isActive: viewModel.isKeptOpen,
                width: buttonWidth
            ) {
                viewModel.setKeptOpen(!viewModel.isKeptOpen)
            }
        } else if item == .whatsNew {
            // One button for both, asked for "for now": a click offers the choice.
            NotchIconButton(
                systemImage: item.layoutSymbol,
                help: "What's New or the tutorial (debug)",
                accent: theme.accentColor(settings.appearance.resolvedAccent),
                width: buttonWidth
            ) {
                var items = [
                    NotchMenu.Item(title: "What's New", symbol: "sparkles") {
                        viewModel.collapse()
                        environment.whatsNew.present()
                    },
                    NotchMenu.Item(title: "Tutorial", symbol: "graduationcap") {
                        viewModel.collapse()
                        // A rerun starts the checklist from the current settings, so looking at it
                        // changes nothing unless a box is changed.
                        environment.onboarding.present(isRerun: true)
                    },
                ]
                #if DEBUG
                // The owner's admin panel: usage, versions, what is not public yet. Never shipped.
                items.append(NotchMenu.Item(title: "Admin", symbol: "chart.bar.xaxis") {
                    viewModel.collapse()
                    environment.adminWindow.show()
                })
                #endif
                NotchMenu.show(items, anchor: "whatsNew", in: viewModel)
            }
            .notchMenuAnchor("whatsNew", in: viewModel)
        }
    }

    @ViewBuilder
    private var battery: some View {
        let status = environment.battery.status
        if status.isPresent {
            HStack(spacing: TopStripLayout.batteryLabelSpacing) {
                if settings.battery.showPercentage {
                    Text("\(status.percentage)%")
                        .font(Typography.timecode)
                        .foregroundStyle(theme.ink.opacity(0.85))
                }
                TransportSymbol.hierarchical(status.symbolName, pointSize: 13, color: status.tint(neutral: theme.ink))
                    // A fixed width, so `TopStripLayout` knows exactly how much room it takes.
                    .frame(width: TopStripLayout.batteryIconWidth)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Battery \(status.percentage) percent")
        }
    }
}

/// A compact icon button for the notch's top strip.
///
/// Colours come from the Notch Style rather than semantic colours, because the notch draws in
/// its style whatever the system appearance is, and a hover fill rather than a border keeps the
/// strip quiet until pointed at.
struct NotchIconButton: View {
    @Environment(\.notchStyle) private var theme
    var systemImage: String
    var help: String
    var accent: Color
    var isActive: Bool = false
    /// Narrowed by `TopStripLayout` when the bar is short of room.
    var width: CGFloat = 28
    var action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            // Through `TransportSymbol`, whose colour always holds: several symbols here (the
            // gauge, the timer, the note) drew white whatever they were given as system images,
            // which only showed once a light Notch Style made white the wrong colour.
            TransportSymbol.image(systemImage, pointSize: 12, weight: .medium)
                .frame(width: width, height: 21)
                .foregroundStyle(foreground)
                .background(
                    NotchElementView(.button, shape: .rounded(6), emphasis: backgroundOpacity)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .animation(Motion.hover, value: isHovering)
    }

    private var foreground: Color {
        if isActive { return accent }
        return theme.ink.opacity(isHovering ? 0.95 : 0.55)
    }

    private var backgroundOpacity: Double {
        if isActive { return 0.14 }
        return isHovering ? 0.08 : 0
    }
}

/// Filled accent button for use inside the notch.
///
/// `.borderedProminent` draws itself in an inactive grey when its window is not key, and the
/// notch panel is deliberately non-activating so it never steals focus. That makes a system
/// prominent button look disabled exactly when it matters, so the notch styles its own.
struct NotchAccentButtonStyle: ButtonStyle {
    var accent: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(accent.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .contentShape(Capsule())
    }
}

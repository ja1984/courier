import CourierCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore

    /// "Github · Courier" for a saved request, else host and path of the open request.
    /// Never the query string: it often carries tokens, and window titles show up in
    /// Mission Control, the Window menu and screen sharing.
    private var windowSubtitle: String {
        guard let tab = store.selectedTab else { return "" }
        if let collection = store.collection(for: tab), let name = tab.savedName {
            return "\(collection.name) · \(name)"
        }
        guard let host = tab.spec.hostLabel else { return "" }
        let path = tab.spec.urlSummary.path
        return path.isEmpty || path == "/" ? host : host + path
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 420)
        } detail: {
            VStack(spacing: 0) {
                if let update = store.updates.available {
                    UpdateBanner(
                        update: update,
                        currentVersion: store.updates.currentVersion,
                        onDownload: store.updates.download,
                        onReleaseNotes: store.updates.openReleaseNotes,
                        onSkip: store.updates.skip,
                        onDismiss: store.updates.dismiss
                    )
                    Divider()
                }
                TabBar(store: store)
                Divider()
                if let tab = store.selectedTab {
                    RequestWorkspace(tab: tab, store: store)
                        .id(tab.id)
                }
            }
            .background(Theme.content)
            .navigationTitle("Courier")
            .navigationSubtitle(windowSubtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    EnvironmentMenu(store: store)
                }
            }
        }
        .alert(
            store.alert?.title ?? "",
            isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } }),
            presenting: store.alert
        ) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
        // Cancelled when the window closes.
        .task { await store.updates.runAutomaticChecks() }
        .sheet(isPresented: $store.isManagingEnvironments) {
            ManageEnvironmentsSheet(store: store)
        }
        .sheet(item: $store.saveRequestTarget) { target in
            if let tab = store.tabs.first(where: { $0.id == target.tabID }) {
                SaveRequestSheet(store: store, tab: tab)
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $store.isConfirmingClearHistory) {
            Button("Clear History", role: .destructive) { store.clearHistory() }
        } message: {
            Text("This removes all \(store.history.count) saved requests. It can't be undone.")
        }
        // ⌘V with a cURL command on the clipboard opens it as a request, wherever focus is.
        // Anything else pastes normally.
        .onLocalEvent(matching: .keyDown) { [store] event in
            let isCommandV = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
                && event.charactersIgnoringModifiers?.lowercased() == "v"
            guard isCommandV,
                  let text = NSPasteboard.general.string(forType: .string),
                  CurlParser.looksLikeCurl(text)
            else { return event }
            store.importCurl(text)
            return nil
        }
    }
}

struct TabBar: View {
    let store: AppStore

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(store.tabs) { tab in
                            TabChip(
                                tab: tab,
                                collection: store.collection(for: tab),
                                isSelected: tab.id == store.selectedTabID,
                                onSelect: {
                                    store.selectedTabID = tab.id
                                    store.scheduleTabsSave()
                                },
                                onClose: { store.closeTab(tab.id) },
                                onHoverChange: { hovering in
                                    if hovering {
                                        hoverTracker.tabID = tab.id
                                    } else if hoverTracker.tabID == tab.id {
                                        hoverTracker.tabID = nil
                                    }
                                }
                            )
                            .id(tab.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                // A scroll view whose edge touches the safe area extends under the (open) sidebar and
                // takes it as a content inset, and SwiftUI then cuts its scroll range short by that
                // inset: the last tabs couldn't be reached. Keeping the edge 1pt off stops the extension.
                .padding(.leading, 1)
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: TabScroll.self) { geometry in
                    // The window's content runs under the sidebar, which gives the strip a leading
                    // inset: its offset goes from -inset (first tab at the edge) to -inset + overflow.
                    let minOffset = -geometry.contentInsets.leading
                    return TabScroll(
                        offset: geometry.contentOffset.x,
                        minOffset: minOffset,
                        maxOffset: minOffset + max(0, geometry.contentSize.width - geometry.containerSize.width),
                        width: geometry.containerSize.width
                    )
                } action: { _, scroll in
                    hoverTracker.scroll = scroll
                    // Only re-render for the arrows when their state actually changes, not on every scrolled point.
                    let newArrows = TabArrows(scroll)
                    if newArrows != arrows { arrows = newArrows }
                }
                .onHover { hoverTracker.isOverTabs = $0 }
                // Floating over the edges, only toward where there's more to see. Inline arrows
                // would change the strip's width as they come and go and shift every tab.
                .overlay(alignment: .leading) {
                    if arrows.canScrollLeft { scrollArrow(.left).transition(.opacity) }
                }
                .overlay(alignment: .trailing) {
                    if arrows.canScrollRight { scrollArrow(.right).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.15), value: arrows)
                .onChange(of: store.selectedTabID) { _, id in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
            Divider().frame(height: 18)
            Button {
                store.newTab()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 6)
            .tooltip("New Tab (⌘T)")
            .accessibilityLabel("New Tab")
        }
        .background(Theme.content)
        // SwiftUI has no middle-click gesture, so watch for it app-wide and
        // close whichever tab the pointer is over.
        .onLocalEvent(matching: .otherMouseUp) { event in
            guard event.buttonNumber == 2, let id = hoverTracker.tabID else { return event }
            hoverTracker.tabID = nil
            store.closeTab(id)
            return nil
        }
        // A horizontal scroll view only follows sideways swipes and Shift-scroll, so with a mouse
        // wheel the tabs couldn't be scrolled at all. Over the tabs, vertical scrolling moves them sideways.
        .onLocalEvent(matching: .scrollWheel) { event in
            let scroll = hoverTracker.scroll
            guard hoverTracker.isOverTabs, scroll.maxOffset > scroll.minOffset,
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
            else { return event }
            // Wheels report lines, trackpads points.
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 24
            let target = min(max(scroll.offset - delta, scroll.minOffset), scroll.maxOffset)
            // Recorded right away so fast wheel ticks build on each other before the view catches up.
            hoverTracker.scroll.offset = target
            scrollPosition.scrollTo(x: target)
            return nil
        }
    }

    private struct TabScroll: Equatable {
        var offset: CGFloat = 0
        var minOffset: CGFloat = 0
        var maxOffset: CGFloat = 0
        var width: CGFloat = 0
    }

    /// Which way the tabs can still scroll.
    private struct TabArrows: Equatable {
        var canScrollLeft = false
        var canScrollRight = false

        init() {}

        init(_ scroll: TabScroll) {
            canScrollLeft = scroll.offset > scroll.minOffset + 0.5
            canScrollRight = scroll.offset < scroll.maxOffset - 0.5
        }
    }

    @State private var arrows = TabArrows()

    private enum ArrowDirection { case left, right }

    /// Scrolls by most of the visible width, keeping a sliver of the previous tabs in view.
    private func scrollArrow(_ direction: ArrowDirection) -> some View {
        Button {
            let scroll = hoverTracker.scroll
            let step = max(scroll.width * 0.8, 120)
            let target = min(max(scroll.offset + (direction == .left ? -step : step), scroll.minOffset), scroll.maxOffset)
            hoverTracker.scroll.offset = target
            withAnimation(.easeOut(duration: 0.2)) { scrollPosition.scrollTo(x: target) }
        } label: {
            Image(systemName: direction == .left ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        // Solid under the button, fading toward the tabs so the cut-off tab reads as "more this way".
        .padding(direction == .left ? .trailing : .leading, 18)
        .background(
            LinearGradient(
                stops: [.init(color: Theme.content, location: 0.55), .init(color: Theme.content.opacity(0), location: 1)],
                startPoint: direction == .left ? .leading : .trailing,
                endPoint: direction == .left ? .trailing : .leading
            )
            .allowsHitTesting(false)
        )
        .tooltip(direction == .left ? "Scroll tabs left" : "Scroll tabs right")
        .accessibilityLabel(direction == .left ? "Scroll tabs left" : "Scroll tabs right")
    }

    @State private var scrollPosition = ScrollPosition()

    /// The tab under the pointer, and the tab strip's hover and scroll state.
    /// A reference type so the event monitors always read the current values.
    private final class HoverTracker {
        var tabID: UUID?
        var isOverTabs = false
        var scroll = TabScroll()
    }

    @State private var hoverTracker = HoverTracker()
}

private struct TabChip: View {
    let tab: RequestTab
    /// The collection this tab's saved request is in, if it's linked to one.
    let collection: RequestCollection?
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onHoverChange: (Bool) -> Void
    @State private var isHovering = false

    private var tabHelp: String {
        var lines: [String] = []
        if !tab.spec.url.isEmpty { lines.append(tab.spec.url) }
        if let collection { lines.append("Saved in “\(collection.name)”") }
        lines.append("Middle-click to close")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: 6) {
            if let collection {
                // Saved in a collection: a dot in its color (gray when it has none).
                Circle()
                    .fill(collection.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.tertiary))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            MethodLabel(method: tab.spec.method)
            Text(tab.title)
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if tab.isLoading {
                ProgressView().controlSize(.mini)
            }
            Button(action: onClose) {
                Group {
                    // Like an editor: unsaved changes show as a dot that turns into the close button on hover.
                    if tab.hasUnsavedChanges && !isHovering {
                        Circle().frame(width: 7, height: 7)
                    } else {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                }
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .opacity(isHovering || isSelected || tab.hasUnsavedChanges ? 1 : 0)
            .tooltip(tab.hasUnsavedChanges ? "Unsaved changes. Press ⌘S to save · Close tab (⌘W)" : "Close tab (⌘W)")
            .accessibilityLabel("Close tab")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: 220)
        // Same soft pill as the other tabs in the app (Keychain Access style).
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.09 : (isHovering ? 0.05 : 0)))
        )
        .contentShape(Capsule(style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            isHovering = hovering
            onHoverChange(hovering)
        }
        .help(tabHelp)
        .accessibilityElement(children: .combine)
        .accessibilityValue([
            collection.map { "In \($0.name)" },
            tab.hasUnsavedChanges ? "Unsaved changes" : nil,
        ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "Close", onClose)
    }
}

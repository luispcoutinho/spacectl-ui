import AppKit
import SwiftUI

// MARK: - Small shared pieces

/// Colored capsule with a status dot: "● Finished".
struct StateBadge: View {
    let state: String?

    var body: some View {
        let color = stateColor(state)
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(prettyState(state)).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(color.opacity(0.15), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.3)))
        .foregroundStyle(color)
        .fixedSize()
    }
}

struct InfoGrid: View {
    let rows: [(String, String)]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.0).foregroundStyle(Theme.muted).gridColumnAlignment(.leading)
                    Text(row.1.isEmpty ? "-" : row.1).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Spinner / error / content for a `Load`, so every tab handles the three states the same way.
struct LoadView<T, Content: View>: View {
    let state: Load<T>
    @ViewBuilder var content: (T) -> Content

    var body: some View {
        switch state {
        case .idle, .loading:
            ProgressView("Loading…").frame(maxWidth: .infinity, minHeight: 80)
        case .failed(let error):
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).padding()
        case .loaded(let value):
            content(value)
        }
    }
}

func yesNo(_ b: Bool?) -> String { b.map { $0 ? "yes" : "no" } ?? "-" }

/// Top-right toolbar pill showing the default Spacelift worker pool's capacity and queue; click to refresh.
struct WorkerPoolStatusButton: View {
    var model: StacksViewModel

    private func color(for pool: WorkerPoolStatus) -> Color {
        if pool.registeredWorkers <= 0 { return .red }
        if pool.busyWorkers >= pool.registeredWorkers || pool.pendingRuns > 0 { return .orange }
        return .green
    }

    private var dotColor: Color {
        switch model.workerPool {
        case .idle, .loading: return Theme.muted
        case .failed: return .red
        case .loaded(let pool): return color(for: pool)
        }
    }

    private func shortName(_ name: String) -> String {
        name.count > 28 ? String(name.prefix(27)) + "…" : name
    }

    private func metrics(for pool: WorkerPoolStatus) -> String {
        let base = "\(pool.busyWorkers)/\(pool.registeredWorkers) busy"
        return pool.pendingRuns > 0 ? "\(base) · \(pool.pendingRuns) queued" : base
    }

    private var helpText: String {
        switch model.workerPool {
        case .idle, .loading:
            return "Loading default worker pool status…"
        case .failed(let error):
            return "Worker pool check failed: \(error)\nClick to retry"
        case .loaded(let pool):
            let idLabel = pool.isPublic ? "public" : (pool.id ?? "-")
            return "\(pool.name) (\(idLabel))\nBusy workers: \(pool.busyWorkers) / \(pool.registeredWorkers)\nQueued runs: \(pool.pendingRuns)\nUpdated \(formatTimestamp(pool.updatedAt.timeIntervalSince1970)) — click to refresh"
        }
    }

    var body: some View {
        Button { model.refreshWorkerPool() } label: {
            HStack(spacing: 6) {
                if model.workerPool.isLoading || model.workerPoolRefreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                }
                switch model.workerPool {
                case .idle, .loading:
                    Text("Worker pool…").font(.caption).foregroundStyle(Theme.muted)
                case .failed:
                    Text("Worker pool unavailable").font(.caption.weight(.medium)).foregroundStyle(.red)
                case .loaded(let pool):
                    let c = color(for: pool)
                    Text(shortName(pool.name)).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                    Text("·").font(.caption).foregroundStyle(Theme.muted)
                    Text(metrics(for: pool))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(c == .green ? Theme.muted : c)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .fixedSize()
        }
        .help(helpText)
    }
}

/// Top-right toolbar pill shown only when the active Spacelift session is missing or expired; click to log in via browser.
struct AuthToolbarButton: View {
    var model: StacksViewModel

    private var helpText: String {
        if model.authenticating {
            return "Finish signing in to Spacelift in your browser, or click to cancel."
        }
        let reason = model.authError ?? "Not authenticated with Spacelift."
        if let url = model.normalizedSpaceliftURL {
            return "Authentication failed (\(url))\n\(reason)\nClick to authenticate in your browser"
        }
        return "Authentication failed\n\(reason)\nClick to configure your Spacelift URL in Settings"
    }

    var body: some View {
        Button { model.handleToolbarAuthTap() } label: {
            HStack(spacing: 6) {
                if model.authenticating {
                    ProgressView().controlSize(.mini)
                    Text("Waiting for browser…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("·").font(.caption).foregroundStyle(Theme.muted)
                    Text("Cancel")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                } else {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text("Auth failed")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    Text("·").font(.caption).foregroundStyle(Theme.muted)
                    Text(model.normalizedSpaceliftURL != nil ? "Log in" : "Set URL")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .fixedSize()
        }
        .help(helpText)
    }
}

// MARK: - Root

struct ContentView: View {
    // Held by the app (not @State): the @State macro plugin ships with Xcode only, not Command Line Tools.
    var model: StacksViewModel

    var body: some View {
        HStack(spacing: 0) {
            StackListView(model: model)
            if !model.sidebarCollapsed {
                SidebarDivider(model: model)
            }
            Group {
                if let id = model.selectedID {
                    StackDetailView(model: model, stackID: id)
                } else {
                    ContentUnavailableView("Select a stack", systemImage: "square.stack.3d.up",
                                           description: Text("Search on the left, or press ⌘K to jump to a stack."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.bg)
                        .background {
                            Button("") { model.refreshWorkerPool() }
                                .keyboardShortcut("r", modifiers: .command)
                                .opacity(0).frame(width: 0, height: 0)
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.showAuthToolbarButton {
                    AuthToolbarButton(model: model)
                }
                if !model.isUnauthenticated {
                    WorkerPoolStatusButton(model: model)
                }
                Button { model.openWorkerPoolsPage() } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .disabled(model.spacectlMissing)
                .help("Open worker pools in browser")
            }
        }
        .toolbarBackground(Theme.bg, for: .windowToolbar)
        .frame(minWidth: 1200, minHeight: 650)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .groupBoxStyle(CardStyle())
        .overlay {
            if model.paletteOpen {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { model.closePalette() }
                    CommandPalette(model: model).padding(.top, 90)
                }
                .transition(.opacity)
            } else if model.settingsOpen {
                ZStack {
                    Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { model.closeSettings() }
                    SettingsOverlay(model: model)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: model.paletteOpen)
        .animation(.easeOut(duration: 0.12), value: model.settingsOpen)
        .sheet(isPresented: Binding(get: { model.triggerSheet }, set: { model.triggerSheet = $0 })) {
            TriggerConfirmSheet(model: model)
        }
        .alert(pendingTitle, isPresented: Binding(
            get: { model.pendingAction != nil && model.pendingAction?.acceptsNote == false },
            set: { if !$0 { model.cancelPending() } }
        )) {
            Button("Cancel", role: .cancel) { model.cancelPending() }
            Button(pendingButton, role: model.pendingAction?.isDestructive == true ? .destructive : nil) {
                model.confirmPending()
            }
        } message: {
            Text(pendingMessage)
        }
        .alert(pendingTitle, isPresented: Binding(
            get: { model.pendingAction?.acceptsNote == true },
            set: { if !$0 { model.cancelPending() } }
        )) {
            TextField("Optional review note", text: Binding(
                get: { model.reviewNote },
                set: { model.reviewNote = $0 }
            ))
            Button("Cancel", role: .cancel) { model.cancelPending() }
            Button(pendingButton, role: model.pendingAction?.isDestructive == true ? .destructive : nil) {
                model.confirmPending()
            }
        } message: {
            Text(pendingMessage)
        }
        .alert("Action failed", isPresented: Binding(get: { model.actionError != nil },
                                                    set: { if !$0 { model.actionError = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    private var pendingTitle: String {
        switch model.pendingAction {
        case .trigger: return "Trigger this stack?"
        case .retry: return "Retry this failed run?"
        case .confirm: return "Confirm and apply this run?"
        case .replan: return "Replan this run?"
        case .discard: return "Discard this run?"
        case .promote: return "Promote this proposed run?"
        case .approve: return "Approve this run?"
        case .reject: return "Reject this run?"
        case nil: return ""
        }
    }

    private var pendingButton: String {
        switch model.pendingAction {
        case .trigger: return "Trigger"
        case .retry: return "Retry"
        case .confirm: return "Confirm"
        case .replan: return "Replan"
        case .discard: return "Discard"
        case .promote: return "Promote"
        case .approve: return "Approve"
        case .reject: return "Reject"
        case nil: return ""
        }
    }

    private var pendingMessage: String {
        switch model.pendingAction {
        case .trigger(let id, let autodeploy):
            return "\(id)\n\nStarts its first run (spacectl stack deploy) at the branch head."
                + (autodeploy ? "\n\nAutodeploy is on, so the run will apply immediately." : "\nThe run waits for a person to confirm it.")
        case .retry(let id, let runID):
            return "\(id)\n\nRetries run \(runID) (spacectl stack retry)."
        case .confirm(let id, let runID, let needsApproval):
            return "\(id)\n\nConfirms unconfirmed run \(runID) (spacectl stack confirm) and starts applying its planned changes immediately."
                + (needsApproval ? "\n\nNote: Spacelift still marks this run as needing approval, so confirming will fail until required approvals are met." : "")
        case .replan(let id, let runID):
            return "\(id)\n\nReplans unconfirmed run \(runID) (spacectl stack replan). Nothing is applied."
        case .discard(let id, let runID):
            return "\(id)\n\nDiscards unconfirmed run \(runID) (spacectl stack discard) without applying any changes."
        case .promote(let id, let runID, let autodeploy):
            return "\(id)\n\nPromotes proposed run \(runID) to a tracked run (spacectl stack promote)."
                + (autodeploy
                   ? "\n\nAutodeploy is on, so the promoted run will apply once its plan succeeds."
                   : "\n\nAutodeploy is off, so the promoted run will wait at Unconfirmed after planning.")
        case .approve(let id, let runID):
            return "\(id)\n\nAdds your approval to run \(runID) (spacectl stack approve). You can include an optional review note below."
        case .reject(let id, let runID):
            return "\(id)\n\nAdds your rejection to run \(runID) (spacectl stack reject), blocking it under the approval policy. You can include an optional review note below."
        case nil:
            return ""
        }
    }
}

// MARK: - Sidebar

struct SidebarDivider: View {
    var model: StacksViewModel

    var body: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: 1)
            .overlay {
                if !model.sidebarCollapsed {
                    Color.clear
                        .frame(width: 7)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { value in
                                    let start = model.sidebarDragStartWidth ?? model.sidebarWidth
                                    model.sidebarDragStartWidth = start
                                    let next = start + value.translation.width
                                    model.sidebarWidth = min(max(next, StacksViewModel.minSidebarWidth),
                                                             StacksViewModel.maxSidebarWidth)
                                }
                                .onEnded { _ in
                                    model.sidebarDragStartWidth = nil
                                }
                        )
                }
            }
    }
}

struct StackListView: View {
    @Bindable var model: StacksViewModel

    private var visibleModes: [SidebarMode] {
        SidebarMode.allCases.filter { $0 != .trigger || model.actionsEnabled }
    }

    var body: some View {
        HStack(spacing: 0) {
            iconRail
                .frame(width: StacksViewModel.sidebarRailWidth)
            Rectangle()
                .fill(Theme.border)
                .frame(width: 1)
            if !model.sidebarCollapsed {
                middlePane
                    .frame(width: model.sidebarWidth)
            }
        }
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .onChange(of: model.query) { model.queryChanged() }
        .onChange(of: model.selectedID) { model.selectionChanged() }
    }

    private var iconRail: some View {
        VStack(spacing: 6) {
            ForEach(visibleModes) { mode in
                let active = !model.sidebarCollapsed && model.sidebarMode == mode
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        if !model.sidebarCollapsed && model.sidebarMode == mode {
                            model.statusFilterPopoverOpen = false
                            model.sidebarCollapsed = true
                        } else {
                            if mode != .search && mode != .trigger { model.statusFilterPopoverOpen = false }
                            model.sidebarMode = mode
                            model.sidebarCollapsed = false
                        }
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 15, weight: active ? .semibold : .regular))
                            .frame(width: 36, height: 34)
                            .background(active ? Theme.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(active ? Theme.accent : Theme.muted)
                        if mode == .trigger && model.triggerRunning {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 6, height: 6)
                                .offset(x: -4, y: 4)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(active ? "Collapse \(mode.rawValue)" : mode.rawValue)
            }
            Spacer()
            Button { model.togglePalette() } label: {
                Image(systemName: "command")
                    .font(.caption.weight(.semibold))
                    .frame(width: 34, height: 28)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.paletteOpen ? Theme.accent : Theme.muted)
            .help("Command palette (⌘K)")

            railSeparator

            if let update = model.availableUpdate {
                Button { model.openReleasesPage() } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 34)
                            .background(Theme.teal.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(Theme.teal)
                        Circle()
                            .fill(Theme.teal)
                            .frame(width: 6, height: 6)
                            .offset(x: -4, y: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Update available (\(update.tag)) — click to open Releases")
            }

            Button { model.toggleSettings() } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: model.settingsOpen ? .semibold : .regular))
                    .frame(width: 36, height: 34)
                    .background(model.settingsOpen ? Theme.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(model.settingsOpen ? Theme.accent : Theme.muted)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")

            railSeparator

            Button {
                withAnimation(.easeOut(duration: 0.14)) { model.toggleSidebar() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 15))
                    .frame(width: 36, height: 34)
                    .foregroundStyle(Theme.muted)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.sidebarCollapsed ? "Expand sidebar (⌃⌘S)" : "Collapse sidebar (⌃⌘S)")
        }
        .padding(.vertical, 10)
        .frame(maxHeight: .infinity)
    }

    private var railSeparator: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(height: 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
    }

    private var middlePane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: model.sidebarMode.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Text(model.sidebarMode.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if model.sidebarMode == .trigger && model.triggerRunning {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(Theme.border)

            if (model.sidebarMode == .search || model.sidebarMode == .trigger) && model.triggerBatch.isEmpty {
                searchControls.padding(12)
            }

            Group {
                switch model.sidebarMode {
                case .search: searchList
                case .favorites: favoritesList
                case .recent: recentList
                case .trigger:
                    TriggerListView(model: model)
                        .padding(.top, model.triggerBatch.isEmpty ? 0 : 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
        }
        .frame(maxHeight: .infinity)
    }

    private var searchControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                searchField
                statusFilterButton
            }
            if model.hasStatusFilter {
                activeStatusFilterBar
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Search stacks (min 2 characters)", text: $model.query).textFieldStyle(.plain)
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
                    .help("Clear search")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }

    private var statusFilterButton: some View {
        Button { model.statusFilterPopoverOpen.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: model.hasStatusFilter
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 14, weight: model.hasStatusFilter ? .semibold : .regular))
                if model.hasStatusFilter {
                    Text("\(model.statusFilterSelection.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(model.hasStatusFilter ? Theme.accent.opacity(0.2) : Theme.card,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(model.hasStatusFilter ? Theme.accent.opacity(0.55) : Theme.border))
            .foregroundStyle(model.hasStatusFilter ? Theme.accent : Theme.muted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.hasStatusFilter
              ? "Status filter (\(model.statusFilterSummary)) — click to edit"
              : "Filter stacks by status")
        .popover(isPresented: $model.statusFilterPopoverOpen, arrowEdge: .bottom) {
            StackStatusFilterPopover(model: model)
        }
    }

    private var activeStatusFilterBar: some View {
        HStack(spacing: 6) {
            Button { model.statusFilterPopoverOpen = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.caption2.weight(.semibold))
                    Text(model.statusFilterSummary)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Edit status filter")
            Spacer(minLength: 4)
            Button { model.clearStatusFilter() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .help("Clear status filter")
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.accent.opacity(0.3)))
    }

    private var favoritesList: some View {
        List(model.favorites, id: \.self, selection: $model.selectedID) { id in
            HStack(spacing: 10) {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).frame(width: 8)
                Text(id).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            .tag(id)
            .padding(.vertical, 3)
            .contextMenu {
                Button("Copy stack link") { model.copyStackLink(id) }
                Button("Remove from favorites") { model.toggleFavorite(id) }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .overlay {
            if model.favorites.isEmpty {
                ContentUnavailableView("No favorite stacks", systemImage: "star",
                                       description: Text("Star a stack in its header or right-click a stack in the sidebar."))
            }
        }
    }

    private var recentList: some View {
        List(model.recents, selection: $model.selectedID) { recent in
            HStack(spacing: 10) {
                Image(systemName: "clock").font(.caption).foregroundStyle(Theme.muted).frame(width: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(recent.id).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Text("Opened \(relativeTime(recent.openedAt))")
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if model.isFavorite(recent.id) {
                    Spacer(minLength: 4)
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                }
            }
            .tag(recent.id)
            .padding(.vertical, 3)
            .contextMenu {
                Button("Copy stack link") { model.copyStackLink(recent.id) }
                Button(model.isFavorite(recent.id) ? "Remove from favorites" : "Add to favorites") {
                    model.toggleFavorite(recent.id)
                }
                Button("Remove from history") { model.removeRecent(recent.id) }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .overlay {
            if model.recents.isEmpty {
                ContentUnavailableView("No recent stacks", systemImage: "clock",
                                       description: Text("Stacks you open show up here."))
            }
        }
    }

    private var footer: some View {
        HStack {
            switch model.sidebarMode {
            case .search, .trigger:
                if model.isSearching { ProgressView().controlSize(.small) }
                Text(stackCountLabel)
                    .font(.caption).foregroundStyle(Theme.muted)
            case .favorites:
                Text(model.favorites.isEmpty ? "" : "\(model.favorites.count) \(model.favorites.count == 1 ? "favorite" : "favorites")")
                    .font(.caption).foregroundStyle(Theme.muted)
            case .recent:
                Text(model.recents.isEmpty ? "" : "\(model.recents.count) recent")
                    .font(.caption).foregroundStyle(Theme.muted)
                if !model.recents.isEmpty {
                    Button("Clear history") { model.clearRecents() }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.sidebar)
    }

    private var stackCountLabel: String {
        guard !model.stacks.isEmpty else { return "" }
        if model.hasStatusFilter {
            return "\(model.filteredStacks.count) of \(model.stacks.count) stacks"
        }
        return "\(model.stacks.count) \(model.stacks.count == 1 ? "stack" : "stacks")"
    }

    private var searchList: some View {
        List(model.filteredStacks, selection: $model.selectedID) { stack in
            HStack(spacing: 10) {
                Circle().fill(stateColor(stack.state)).frame(width: 8, height: 8)
                    .shadow(color: stateColor(stack.state).opacity(0.7), radius: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(stack.id).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Text("\(prettyState(stack.state)) · \(stack.trackedCommit?.authorName ?? "-")")
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if model.isFavorite(stack.id) {
                    Spacer(minLength: 4)
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                }
            }
            .tag(stack.id)
            .padding(.vertical, 3)
            .contextMenu {
                Button("Copy stack link") { model.copyStackLink(stack.id) }
                Button(model.isFavorite(stack.id) ? "Remove from favorites" : "Add to favorites") {
                    model.toggleFavorite(stack.id)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .overlay { overlayContent }
    }

    @ViewBuilder private var overlayContent: some View {
        if model.spacectlMissing {
            ContentUnavailableView {
                Label("spacectl not found", systemImage: "exclamationmark.triangle")
            } description: {
                Text(SpacectlError.notFound.localizedDescription)
            } actions: {
                HStack(spacing: 8) {
                    Button("Check Again") { model.verifySpacectl(manual: true) }
                    Button("Open Settings") { model.openSettings() }
                }
            }
        } else if let error = model.searchError {
            ContentUnavailableView("Search failed", systemImage: "xmark.octagon", description: Text(error))
        } else if model.stacks.isEmpty && !model.isSearching {
            if model.query.trimmingCharacters(in: .whitespaces).count < 2 {
                ContentUnavailableView("Search for stacks", systemImage: "magnifyingglass",
                                       description: Text("Type at least 2 characters. Listing every stack is too slow, so searching happens on the server."))
            } else {
                ContentUnavailableView.search(text: model.query)
            }
        } else if model.filteredStacks.isEmpty && !model.isSearching {
            ContentUnavailableView {
                Label("No matching stacks", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("None of the \(model.stacks.count) searched \(model.stacks.count == 1 ? "stack matches" : "stacks match") the status filter (\(model.statusFilterSummary)).")
            } actions: {
                Button("Clear status filter") { model.clearStatusFilter() }
            }
        }
    }
}

struct StackStatusFilterPopover: View {
    @Bindable var model: StacksViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Filter by status")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if model.hasStatusFilter {
                    Button("Reset") { model.clearStatusFilter() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
            }

            Picker("Mode", selection: $model.statusFilterMode) {
                ForEach(StackStatusFilterMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(model.statusFilterMode == .include
                 ? "Show stacks matching any selected status."
                 : "Hide stacks matching any selected status.")
                .font(.caption)
                .foregroundStyle(Theme.muted)

            HStack(spacing: 8) {
                Button {
                    if model.isExcludingOnlyFinished {
                        model.clearStatusFilter()
                    } else {
                        model.filterNotFinished()
                    }
                } label: {
                    Text("Not FINISHED")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(model.isExcludingOnlyFinished ? Theme.accent.opacity(0.24) : Theme.card,
                                    in: Capsule())
                        .overlay(Capsule().stroke(model.isExcludingOnlyFinished ? Theme.accent.opacity(0.6) : Theme.border))
                        .foregroundStyle(model.isExcludingOnlyFinished ? Theme.accent : .primary)
                }
                .buttonStyle(.plain)
                .help("Show all matching stacks that are not in FINISHED status")

                Spacer()

                Button("Select all") { model.selectAllStatuses() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                    .disabled(model.statusFilterMode == .include
                              && model.statusFilterSelection.count == StackStatus.allCases.count)

                Button("Clear") { model.clearStatusFilter() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                    .disabled(!model.hasStatusFilter)
            }

            Divider().overlay(Theme.border)

            VStack(spacing: 2) {
                ForEach(StackStatus.allCases) { status in
                    statusRow(status)
                }
            }
        }
        .padding(14)
        .frame(width: 272)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }

    private func statusRow(_ status: StackStatus) -> some View {
        let selected = model.statusFilterSelection.contains(status)
        let count = model.statusCount(status)
        return Button {
            model.toggleStatusFilter(status)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
                Circle()
                    .fill(stateColor(status.rawValue))
                    .frame(width: 7, height: 7)
                Text(status.rawValue)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                Spacer()
                if !model.stacks.isEmpty {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(count > 0 ? Theme.muted : Theme.muted.opacity(0.45))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(selected ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Detail container

struct StackDetailView: View {
    @Bindable var model: StacksViewModel
    let stackID: String

    private var currentState: String? {
        model.stack.value?.state ?? model.stacks.first { $0.id == stackID }?.state
    }

    private var subtitle: String {
        if let s = model.stack.value {
            return [s.repository, s.branch].compactMap { $0 }.joined(separator: " · ")
        }
        return model.stacks.first { $0.id == stackID }?.trackedCommit?.authorName ?? ""
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(stackID).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            StateBadge(state: currentState)
            Spacer()
            Button { model.copyStackLink(stackID) } label: {
                Image(systemName: model.copiedStackLink ? "checkmark" : "link")
            }
            .buttonStyle(.bordered)
            .help("Copy stack link")
            Button { model.toggleFavorite(stackID) } label: {
                Image(systemName: model.isFavorite(stackID) ? "star.fill" : "star")
                    .foregroundStyle(model.isFavorite(stackID) ? .yellow : .primary)
            }
            .buttonStyle(.bordered)
            .help(model.isFavorite(stackID) ? "Remove from favorites" : "Add to favorites")
            Button { model.closeStack() } label: { Image(systemName: "xmark") }
                .buttonStyle(.bordered)
                .help("Close stack (Esc)")
            if model.actionsEnabled {
                Button { model.requestTrigger() } label: { Label("Trigger", systemImage: "play.fill") }
                    .buttonStyle(.bordered)
                    .disabled(!model.canTriggerFirstRun)
                    .help(model.triggerButtonHelp)
            }
            Button { model.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r", modifiers: .command)
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(DetailTab.allCases) { t in
                    let selected = model.tab == t
                    Button { model.tab = t } label: {
                        Label(t.rawValue, systemImage: t.icon)
                            .font(.callout.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(selected ? Theme.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(selected ? Theme.accent : Theme.muted)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().overlay(Theme.border)

            Group {
                switch model.tab {
                case .overview:    ScrollView { OverviewSections(model: model).padding(16) }
                case .history:     RunHistoryView(model: model)
                case .logs:        LogsPane(model: model, streamer: model.logs, follow: false)
                case .live:        LogsPane(model: model, streamer: model.live, follow: true)
                case .outputs:     OutputsSection(model: model, embedded: false)
                case .environment: EnvironmentSection(model: model, embedded: false)
                case .everything:  EverythingView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
        .background {
            // Invisible: carries the Esc shortcut without adding a second visible button.
            Button("") { model.closeStack(viaEscape: true) }
                .keyboardShortcut(.escape, modifiers: [])
                .opacity(0).frame(width: 0, height: 0)
        }
        .onAppear { model.ensure(model.tab) }
        .onChange(of: model.tab) { model.ensure(model.tab) }
    }
}

// MARK: - Overview (mirrors `spacectl stack show`)

struct OverviewSections: View {
    var model: StacksViewModel

    var body: some View {
        LoadView(state: model.stack) { s in
            VStack(alignment: .leading, spacing: 16) {
                LatestRunSection(model: model)
                GroupBox("Stack") {
                    InfoGrid(rows: [
                        ("Name", s.name),
                        ("State", s.state ?? "-"),
                        ("State set", formatTimestamp(s.stateSetAt)),
                        ("Description", s.description ?? ""),
                        ("Labels", (s.labels ?? []).map { "[\($0)]" }.joined(separator: " ")),
                    ])
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 16, alignment: .top)], spacing: 16) {
                GroupBox("VCS settings") {
                    InfoGrid(rows: [
                        ("Provider", (s.provider ?? "-").replacingOccurrences(of: "_", with: " ").capitalized),
                        ("Repository", s.repository ?? "-"),
                        ("Branch", s.branch ?? "-"),
                        ("Commit", [s.trackedCommit?.hash.map { String($0.prefix(8)) }, s.trackedCommit?.authorName]
                            .compactMap { $0 }.joined(separator: " by ")),
                        ("Message", s.trackedCommit?.message ?? ""),
                    ])
                }
                GroupBox("Backend") {
                    InfoGrid(rows: [("Vendor", s.VendorConfig?.vendor ?? "-")]
                        + (s.VendorConfig?.settings ?? []).map { ($0.key, $0.value) }
                        + [("Managed state", yesNo(s.managesStateFile))])
                }
                GroupBox("Settings") {
                    InfoGrid(rows: [
                        ("Administrative", yesNo(s.administrative)),
                        ("Worker pool", s.workerPool.map { "\($0.name ?? "-") (\($0.id ?? "-"))" } ?? "public"),
                        ("Autodeploy", yesNo(s.autodeploy)),
                        ("Autoretry", yesNo(s.autoretry)),
                        ("Local preview enabled", yesNo(s.localPreviewEnabled)),
                        ("Project root", s.projectRoot ?? ""),
                        ("Additional project globs", (s.additionalProjectGlobs ?? []).joined(separator: ", ")),
                        ("Runner image", s.runnerImage ?? "default"),
                        ("Terraform version", s.terraformVersion ?? ""),
                    ])
                }
                GroupBox("Attached contexts") {
                    if let contexts = s.AttachedContexts, !contexts.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(contexts) { c in
                                DisclosureGroup("\(c.name ?? c.id)  (\((c.config ?? []).count) items)") {
                                    // Names only; Spacelift does not expose write-only values.
                                    VStack(alignment: .leading, spacing: 2) {
                                        ForEach(c.config ?? [], id: \.id) { item in
                                            Text("\(item.id)  ·  \((item.type ?? "").replacingOccurrences(of: "_", with: " ").lowercased())")
                                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 8)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("None").foregroundStyle(Theme.muted)
                    }
                }
                GroupBox("Attached policies") {
                    if let policies = s.AttachedPolicies, !policies.isEmpty {
                        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                            GridRow { Text("Name").bold(); Text("Type").bold() }
                            Divider()
                            ForEach(policies) { p in
                                GridRow {
                                    Text(p.name ?? p.id).textSelection(.enabled)
                                    Text((p.type ?? "-").replacingOccurrences(of: "_", with: " ").capitalized)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("None").foregroundStyle(Theme.muted)
                    }
                }
                }
            }
        }
    }
}

// MARK: - Latest run

struct RunInfoGrid: View {
    var model: StacksViewModel
    let run: Run

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InfoGrid(rows: [
                ("Run", run.id),
                ("Type", run.kind.rawValue),
                ("State", run.state + (run.isMostRecent == true ? " (most recent)" : "")),
                ("Triggered", "\(run.triggeredBy ?? "-") at \(formatTimestamp(run.createdAt))"),
                ("Title", run.title ?? "-"),
                ("Commit", [run.commit?.hash.map { String($0.prefix(8)) }, run.commit?.authorName]
                    .compactMap { $0 }.joined(separator: " by ")),
                ("Approval", run.needsApproval == true ? "needed" : "not needed"),
            ])
            if model.actionsEnabled && run.hasAvailableActions {
                Divider().overlay(Theme.border)
                RunActionsBar(model: model, run: run)
            }
        }
    }
}

/// Inline action buttons shared by the Overview latest-run card and the Run history details popover.
struct RunActionsBar: View {
    var model: StacksViewModel
    let run: Run

    private var writeHelp: String {
        model.canWriteStack ? "" : "You do not have write permission on this stack."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if run.canReview {
                    Button { model.requestApprove(run) } label: {
                        Label("Approve", systemImage: "checkmark.seal")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.actionBusy)
                    .help("Approve this run (spacectl stack approve)")

                    Button(role: .destructive) { model.requestReject(run) } label: {
                        Label("Reject", systemImage: "xmark.seal")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.actionBusy)
                    .help("Reject this run (spacectl stack reject)")
                }

                if run.canReview && (run.canConfirmOrDiscard || run.canPromote || run.canRetry) {
                    Divider().frame(height: 16).overlay(Theme.border)
                }

                if run.canConfirmOrDiscard {
                    if run.canReview {
                        Button { model.requestConfirm(run) } label: {
                            Label("Confirm", systemImage: "play.fill")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.actionBusy || !model.canWriteStack)
                        .help(model.canWriteStack ? "Confirm and apply planned changes (spacectl stack confirm)" : writeHelp)
                    } else {
                        Button { model.requestConfirm(run) } label: {
                            Label("Confirm", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.actionBusy || !model.canWriteStack)
                        .help(model.canWriteStack ? "Confirm and apply planned changes (spacectl stack confirm)" : writeHelp)
                    }

                    Button { model.requestReplan(run) } label: {
                        Label("Replan", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.actionBusy || !model.canWriteStack)
                    .help(model.canWriteStack ? "Replan this unconfirmed run (spacectl stack replan)" : writeHelp)

                    Button(role: .destructive) { model.requestDiscard(run) } label: {
                        Label("Discard", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.actionBusy || !model.canWriteStack)
                    .help(model.canWriteStack ? "Discard this unconfirmed run (spacectl stack discard)" : writeHelp)
                }

                if run.canPromote {
                    Button { model.requestPromote(run) } label: {
                        Label("Promote", systemImage: "arrow.up.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.actionBusy || !model.canWriteStack)
                    .help(model.canWriteStack ? "Promote proposed run to a tracked run (spacectl stack promote)" : writeHelp)
                }

                if run.canRetry {
                    Button { model.requestRetry(run) } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.actionBusy || !model.canWriteStack)
                    .help(model.canWriteStack ? "Retry this failed run (spacectl stack retry)" : writeHelp)
                }

                Spacer(minLength: 0)
            }
            .controlSize(.small)

            if !model.canWriteStack && (run.canConfirmOrDiscard || run.canPromote || run.canRetry) {
                Text("Read-only access on this stack — write actions are disabled.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Right-click menu items for a single run in Run history.
struct RunContextMenuActions: View {
    var model: StacksViewModel
    let run: Run

    var body: some View {
        if run.canReview {
            Button("Approve run") { model.requestApprove(run) }
                .disabled(model.actionBusy)
            Button("Reject run", role: .destructive) { model.requestReject(run) }
                .disabled(model.actionBusy)
        }
        if run.canReview && (run.canConfirmOrDiscard || run.canPromote || run.canRetry) {
            Divider()
        }
        if run.canConfirmOrDiscard {
            Button("Confirm run") { model.requestConfirm(run) }
                .disabled(model.actionBusy || !model.canWriteStack)
            Button("Replan run") { model.requestReplan(run) }
                .disabled(model.actionBusy || !model.canWriteStack)
            Button("Discard run", role: .destructive) { model.requestDiscard(run) }
                .disabled(model.actionBusy || !model.canWriteStack)
        }
        if run.canPromote {
            Button("Promote proposed run") { model.requestPromote(run) }
                .disabled(model.actionBusy || !model.canWriteStack)
        }
        if run.canRetry {
            Button("Retry failed run") { model.requestRetry(run) }
                .disabled(model.actionBusy || !model.canWriteStack)
        }
    }
}

struct LatestRunSection: View {
    var model: StacksViewModel

    var body: some View {
        LoadView(state: model.runs) { runs in
            if let r = model.latestRun {
                GroupBox(r.kind == .tracked ? "Latest tracked run" : "Latest run") {
                    RunInfoGrid(model: model, run: r)
                }
            } else {
                NoRunsView(model: model)
            }
        }
    }
}

// MARK: - Tables (shared by their own tab and by Everything)

private func tableHeight(_ rows: Int, embedded: Bool) -> CGFloat? {
    embedded ? CGFloat(min(max(rows, 1), 12)) * 26 + 34 : nil
}

struct ChangesSection: View {
    var model: StacksViewModel
    let embedded: Bool

    var body: some View {
        LoadView(state: model.changesState(for: model.effectiveRunID)) { rows in
            if rows.isEmpty {
                ContentUnavailableView("No resource changes for this run", systemImage: "checkmark.circle")
            } else {
                Table(rows) {
                    TableColumn("Change", value: \.type).width(min: 60, ideal: 80)
                    TableColumn("Resource") { Text($0.address).textSelection(.enabled) }
                    TableColumn("Previous address", value: \.previous).width(min: 80, ideal: 160)
                }
                .frame(height: tableHeight(rows.count, embedded: embedded))
                .tableSurface(embedded: embedded)
            }
        }
        .task(id: model.effectiveRunID) { model.ensureChanges() }
    }
}

/// Run list on top, the selected run's changes below: changes always say which run they belong to.
struct RunHistoryView: View {
    @Bindable var model: StacksViewModel

    var body: some View {
        VSplitView {
            HistorySection(model: model, embedded: false)
                .frame(minHeight: 160)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Changes").font(.headline)
                    if let id = model.effectiveRunID {
                        Text("· run \(id)").font(.callout.monospaced()).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                ChangesSection(model: model, embedded: false)
            }
            .frame(minHeight: 140)
        }
        .background {
            Button("") { model.detailsRunID = model.detailsRunID == nil ? model.effectiveRunID : nil }
                .keyboardShortcut("i", modifiers: .command)
                .opacity(0).frame(width: 0, height: 0)
        }
    }
}

struct RunKindPill: View {
    let kind: RunKind

    private var color: Color {
        switch kind {
        case .tracked: return Theme.teal
        case .proposed: return .orange
        case .drift: return .yellow
        }
    }

    var body: some View {
        Text(kind.rawValue)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

struct HistorySection: View {
    @Bindable var model: StacksViewModel
    let embedded: Bool

    private var hasNonTrackedRuns: Bool {
        (model.runs.value ?? []).contains { $0.kind != .tracked }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            LoadView(state: model.runs) { all in
                let runs = all.filter { model.runFilter.includes($0) }
                if all.isEmpty {
                    NoRunsView(model: model)
                } else if runs.isEmpty {
                    ContentUnavailableView("No \(model.runFilter.rawValue.lowercased()) runs", systemImage: "tray")
                } else {
                    table(runs)
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            // Only worth showing when the stack has proposed or drift runs next to the tracked ones.
            if hasNonTrackedRuns {
                Picker("Show", selection: $model.runFilter) {
                    ForEach(RunFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .frame(maxWidth: 380)
            }
            Spacer()
            if model.runsRefreshing {
                ProgressView().controlSize(.mini)
            }
            if let updatedAt = model.runsUpdatedAt {
                Text("Updated \(updatedAt.formatted(date: .omitted, time: .standard))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            HStack(spacing: 6) {
                Text("Auto-refresh (\(StacksViewModel.runHistoryRefreshSeconds)s)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.autoRefreshRuns ? .primary : Theme.muted)
                    .contentShape(Rectangle())
                    .onTapGesture { model.autoRefreshRuns.toggle() }
                Toggle("Auto-refresh run history every \(StacksViewModel.runHistoryRefreshSeconds) seconds",
                       isOn: $model.autoRefreshRuns)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
            }
            .fixedSize()
            .help("Automatically refresh run history every \(StacksViewModel.runHistoryRefreshSeconds) seconds")
        }
        .padding(.horizontal, embedded ? 0 : 16)
        .padding(.top, embedded ? 0 : 12)
        .padding(.bottom, embedded ? 8 : 0)
    }

    private func table(_ runs: [Run]) -> some View {
        // Selecting a run chooses the run whose changes, Logs and Live logs are shown (default: latest tracked).
        Table(runs, selection: Binding(get: { model.effectiveRunID }, set: { model.logRunID = $0 })) {
            TableColumn("") { run in
                Button { model.detailsRunID = model.detailsRunID == run.id ? nil : run.id } label: {
                    Image(systemName: "info.circle").foregroundStyle(Theme.muted)
                }
                .buttonStyle(.borderless)
                .help("Run details (⌘I)")
                .popover(isPresented: Binding(
                    get: { model.detailsRunID == run.id },
                    set: { if !$0 && model.detailsRunID == run.id { model.detailsRunID = nil } }
                ), arrowEdge: .trailing) {
                    RunInfoGrid(model: model, run: run).padding(16).frame(width: 480)
                }
            }.width(28)
            TableColumn("Run") { Text($0.id).textSelection(.enabled) }.width(min: 200, ideal: 240)
            TableColumn("Type") { RunKindPill(kind: $0.kind) }.width(min: 80, ideal: 90)
            TableColumn("State") { StateBadge(state: $0.state) }.width(min: 90, ideal: 110)
            TableColumn("When") { Text(formatTimestamp($0.createdAt)) }.width(min: 150, ideal: 180)
            TableColumn("Trigger") { Text($0.triggeredBy ?? "-") }.width(min: 80, ideal: 100)
            TableColumn("Author") { Text($0.commit?.authorName ?? "-") }.width(min: 80, ideal: 120)
            TableColumn("Title") { Text($0.title ?? "-") }
        }
        .frame(height: tableHeight(runs.count, embedded: embedded))
        .tableSurface(embedded: embedded)
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first {
                Button("Details") { model.showDetails(id) }
                Button("Open logs") { model.openLogs(id) }
                Button("Follow live") { model.openLogs(id, live: true) }
                    .disabled(!(runs.first { $0.id == id }?.isInProgress ?? false))
                Button("Copy run link") { model.copyRunLink(id) }
                if model.actionsEnabled, let run = runs.first(where: { $0.id == id }), run.hasAvailableActions {
                    Divider()
                    RunContextMenuActions(model: model, run: run)
                }
            }
        } primaryAction: { ids in
            if let id = ids.first { model.openLogs(id) }
        }
    }
}

struct OutputsSection: View {
    @Bindable var model: StacksViewModel
    let embedded: Bool

    private func filtered(_ rows: [OutputRow]) -> [OutputRow] {
        let f = model.outputFilter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return rows }
        return rows.filter {
            $0.output.lowercased().contains(f) || $0.path.lowercased().contains(f) || $0.value.lowercased().contains(f)
        }
    }

    var body: some View {
        LoadView(state: model.outputs) { all in
            if all.isEmpty {
                ContentUnavailableView("No outputs", systemImage: "tray")
            } else {
                let rows = filtered(all)
                VStack(spacing: 0) {
                    if !embedded {
                        TextField("Filter outputs", text: $model.outputFilter)
                            .textFieldStyle(.roundedBorder).padding([.horizontal, .top], 16)
                    }
                    Table(rows) {
                        TableColumn("Output", value: \.output).width(min: 80, ideal: 120)
                        TableColumn("Path", value: \.path).width(min: 160, ideal: 280)
                        TableColumn("Value") { Text($0.value).textSelection(.enabled) }
                    }
                    .frame(height: tableHeight(rows.count, embedded: embedded))
                    .tableSurface(embedded: embedded)
                }
            }
        }
    }
}

struct EnvironmentSection: View {
    @Bindable var model: StacksViewModel
    let embedded: Bool

    private func filtered(_ rows: [EnvRow]) -> [EnvRow] {
        let f = model.environmentFilter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return rows }
        return rows.filter {
            $0.name.lowercased().contains(f) || $0.type.lowercased().contains(f)
                || $0.value.lowercased().contains(f) || $0.context.lowercased().contains(f)
        }
    }

    var body: some View {
        LoadView(state: model.environment) { all in
            if all.isEmpty {
                ContentUnavailableView("No environment variables", systemImage: "tray")
            } else {
                let rows = filtered(all)
                VStack(spacing: 0) {
                    if !embedded {
                        TextField("Filter environment", text: $model.environmentFilter)
                            .textFieldStyle(.roundedBorder).padding([.horizontal, .top], 16)
                    }
                    Table(rows) {
                        TableColumn("Name") { Text($0.name).textSelection(.enabled) }.width(min: 180, ideal: 260)
                        TableColumn("Type", value: \.type).width(min: 100, ideal: 150)
                        TableColumn("Value") { Text($0.value).textSelection(.enabled) }
                        TableColumn("Context", value: \.context).width(min: 100, ideal: 180)
                    }
                    .frame(height: tableHeight(rows.count, embedded: embedded))
                    .tableSurface(embedded: embedded)
                }
            }
        }
    }
}

// MARK: - Everything (all but logs, like the script)

struct EverythingView: View {
    @Bindable var model: StacksViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                OverviewSections(model: model)
                GroupBox("Changes") { ChangesSection(model: model, embedded: true) }
                GroupBox("Run history") { HistorySection(model: model, embedded: true) }
                GroupBox("Outputs") { OutputsSection(model: model, embedded: true) }
                GroupBox("Environment") { EnvironmentSection(model: model, embedded: true) }
            }
            .padding(16)
        }
    }
}

// MARK: - Logs / Live logs

private let logPhases = ["", "QUEUED", "PREPARING", "INITIALIZING", "PLANNING", "APPLYING", "FINISHED"]

struct LogsPane: View {
    @Bindable var model: StacksViewModel
    let streamer: LogStreamer
    let follow: Bool

    /// Restart the stream whenever the run (or, for static logs, the phase) changes.
    private var streamKey: String { "\(model.effectiveRunID ?? "-")|\(follow ? "" : model.logPhase)" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Run", selection: runBinding) {
                    ForEach(model.runs.value ?? []) { run in
                        Text("\(run.id.prefix(8))…  \(run.kind.rawValue)  \(run.state)  \(formatTimestamp(run.createdAt))").tag(Optional(run.id))
                    }
                }
                .frame(maxWidth: 420)
                .disabled((model.runs.value ?? []).isEmpty)

                if !follow {
                    Picker("Phase", selection: $model.logPhase) {
                        ForEach(logPhases, id: \.self) { Text($0.isEmpty ? "All phases" : $0).tag($0) }
                    }
                    .frame(maxWidth: 220)
                }

                Toggle("Auto-scroll", isOn: $model.autoscroll).toggleStyle(.checkbox)

                Spacer()

                if streamer.isRunning { ProgressView().controlSize(.small) }
                if follow {
                    if streamer.isRunning {
                        Button("Stop") { streamer.stop() }
                    } else {
                        Button("Follow again") { model.startLogs(streamer, follow: true) }
                            .disabled(model.effectiveRunID == nil)
                    }
                }
                Button { model.copyRunLink(model.effectiveRunID) } label: {
                    Image(systemName: model.copiedRunLink ? "checkmark" : "link")
                }
                .buttonStyle(.bordered)
                .disabled(model.effectiveRunID == nil)
                .help("Copy run link")
                Button { model.downloadLogs(streamer, follow: follow) } label: {
                    Image(systemName: "arrow.down.to.line")
                }
                .buttonStyle(.bordered)
                .disabled(!streamer.hasLogs)
                .help("Download logs")
            }
            .padding(10)

            Divider()

            if let error = model.runs.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).padding()
                Spacer()
            } else if case .loaded(let runs) = model.runs, runs.isEmpty {
                ContentUnavailableView("No runs", systemImage: "tray")
            } else if model.runs.isLoading || model.runs.needsLoad && model.effectiveRunID == nil {
                ProgressView("Loading runs…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if let error = streamer.error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).padding(8)
                }
                LogTextView(streamer: streamer, autoscroll: model.autoscroll)
            }
        }
        .task(id: streamKey) { model.startLogs(streamer, follow: follow) }
        .onDisappear { streamer.stop() }
    }

    private var runBinding: Binding<String?> {
        Binding(get: { model.effectiveRunID }, set: { model.logRunID = $0 })
    }
}

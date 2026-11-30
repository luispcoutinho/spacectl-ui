import Foundation

extension StacksViewModel {
    var normalizedSpaceliftURL: String? {
        Spacectl.normalizeEndpoint(spaceliftURL)
    }

    var derivedProfileAlias: String? {
        normalizedSpaceliftURL.map { Spacectl.deriveAlias(for: $0, profiles: knownProfiles) }
    }

    var showAuthToolbarButton: Bool {
        !spacectlMissing && isUnauthenticated
    }

    // MARK: Settings overlay

    func openSettings() {
        if paletteOpen { closePalette() }
        loginSucceeded = false
        settingsOpen = true
        verifySpacectl()
    }

    func closeSettings() {
        settingsOpen = false
    }

    func toggleSettings() {
        settingsOpen ? closeSettings() : openSettings()
    }

    // MARK: CLI & profile discovery

    func verifySpacectl(manual: Bool = false) {
        let wasMissing = spacectlMissing
        cliCheckTask?.cancel()
        checkingSpacectl = true
        cliCheckTask = Task {
            defer { if !Task.isCancelled { checkingSpacectl = false } }
            let detected = await Spacectl.detectCLI()
            if Task.isCancelled { return }
            spacectlInfo = detected
            guard detected != nil else {
                isUnauthenticated = false
                activeProfile = nil
                knownProfiles = []
                workerPool = .failed("spacectl not found")
                return
            }
            await refreshProfileInfo()
            if Task.isCancelled { return }
            if manual || wasMissing {
                refreshWorkerPool()
                if query.trimmingCharacters(in: .whitespaces).count >= 2 { queryChanged() }
                if selectedID != nil { refresh() }
            }
        }
    }

    func refreshProfileInfo() async {
        let list = await Spacectl.profiles()
        if Task.isCancelled { return }
        knownProfiles = list
        activeProfile = list.first(where: { $0.current == true })
        if !settingsOpen,
           spaceliftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let seed = activeProfile?.endpoint ?? list.first?.endpoint,
           !seed.isEmpty {
            spaceliftURL = seed
        }
        if let env = ProcessInfo.processInfo.environment["SPACELIFT_API_KEY_ENDPOINT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
            endpoint = env.hasSuffix("/") ? String(env.dropLast()) : env
        } else {
            endpoint = activeProfile?.endpoint ?? normalizedSpaceliftURL
        }
    }

    // MARK: Auth health & browser login

    func markAuthenticated() {
        authCheckTask?.cancel()
        authCheckTask = nil
        isUnauthenticated = false
        authError = nil
    }

    func inspectErrorForAuth(_ error: Error) {
        if case SpacectlError.notFound = error {
            spacectlInfo = nil
            isUnauthenticated = false
            return
        }
        guard !spacectlMissing else {
            isUnauthenticated = false
            return
        }
        let msg = error.localizedDescription
        if Spacectl.isNetworkError(msg) { return }
        if Spacectl.isMissingSessionError(msg) {
            isUnauthenticated = true
            authError = "No active Spacelift session."
            return
        }
        guard authCheckTask == nil else { return }
        authCheckTask = Task {
            defer { authCheckTask = nil }
            switch await Spacectl.verifySession() {
            case .authenticated:
                if !Task.isCancelled { markAuthenticated() }
            case .unauthenticated(let reason):
                if !Task.isCancelled {
                    isUnauthenticated = true
                    authError = reason
                }
            case .indeterminate:
                break
            }
        }
    }

    func handleToolbarAuthTap() {
        if authenticating {
            cancelAuthentication()
        } else if normalizedSpaceliftURL != nil {
            authenticateWithBrowser()
        } else {
            openSettings()
        }
    }

    func authenticateWithBrowser() {
        guard Spacectl.locate() != nil else {
            spacectlInfo = nil
            loginError = SpacectlError.notFound.localizedDescription
            return
        }
        guard let targetEndpoint = normalizedSpaceliftURL else {
            loginError = "Enter a valid Spacelift URL (for example https://your-org.app.spacelift.io)."
            if !settingsOpen { openSettings() }
            return
        }
        if spaceliftURL != targetEndpoint { spaceliftURL = targetEndpoint }
        let alias = Spacectl.deriveAlias(for: targetEndpoint, profiles: knownProfiles)

        authTask?.cancel()
        authenticating = true
        loginError = nil
        loginSucceeded = false

        authTask = Task {
            defer { if !Task.isCancelled { authenticating = false } }
            do {
                try await Spacectl.loginWithBrowser(alias: alias, endpoint: targetEndpoint)
                if Task.isCancelled { return }
                markAuthenticated()
                loginSucceeded = true
                await refreshProfileInfo()
                refreshWorkerPool()
                if query.trimmingCharacters(in: .whitespaces).count >= 2 { queryChanged() }
                if selectedID != nil { refresh() }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                loginError = error.localizedDescription
                if !settingsOpen { settingsOpen = true }
            }
        }
    }

    func cancelAuthentication() {
        authTask?.cancel()
        authTask = nil
        authenticating = false
    }
}

#if os(macOS)
import Darwin
import Darwin.ncurses
import Foundation

/// The write end of the pipe that the signal handler writes to. A signal handler can only call a few
/// functions safely, so it writes the signal number, and a thread does the rest.
private var signalPipeWriteEnd: Int32 = -1

/// Proof of concept: a full-screen ncurses view of a mutation run, started with `muter run --tui`.
///
/// The screen has four panels: the logo, the project settings and the run data on the left, the progress
/// and a running log on the right. The dashboard listens to the notifications that the `Logger` also
/// listens to, so the mutation steps do not change. It draws on the terminal through a copy of the
/// standard output, and sends the standard output and standard error of Muter into a pipe. The lines
/// that Muter prints go to the running log. When the run ends, the dashboard closes the screen and prints
/// the report as usual.
///
/// The macOS SDK marks the ncurses functions as available from macOS 15. On older systems, `--tui` keeps
/// the normal output.
@available(macOS 15, *)
final class TerminalDashboard {
    /// The dashboard of this process, so that `atexit` can close the screen when Muter exits on an error.
    private static var active: TerminalDashboard?

    private let queue = DispatchQueue(label: "muter.terminal-dashboard")
    private let notificationCenter: NotificationCenter
    private let options: Run.Options

    private var screen: OpaquePointer?
    private var terminalFile: UnsafeMutablePointer<FILE>?
    private var terminalDescriptor: Int32 = -1
    private var savedStandardOutput: Int32 = -1
    private var savedStandardError: Int32 = -1
    private let outputReaderFinished = DispatchSemaphore(value: 0)
    private var observers: [NSObjectProtocol] = []
    private var timer: DispatchSourceTimer?
    private var lastSize = (rows: 0, columns: 0)

    // What the dashboard shows.
    private var phase = "Starting"
    private var mutantCount = 0
    private var fileCount = 0
    private var testedMutants = 0
    private var outcomes: [TestSuiteOutcome: Int] = [:]
    private var swiftFileCount: Int?
    private var mutatedProjectPath: String?
    private var configuration: MuterConfiguration?
    private var configurationPath = ""
    /// Muter changes its working directory to the mutated copy, so the project folder is kept at the start.
    private let projectPath: String
    private let muterVersion: String
    private let timeZone: TimeZone
    private let now: () -> Date
    /// The running log: the lines that Muter prints, and a line for each tested mutant.
    private var logEntries: [(text: String, color: Int16?)] = []
    /// Muter prints its logo first. The running log starts after the line under it.
    private var isPastBanner = false
    private var logoLines: [[(text: String, color: Int16?)]] = []
    private let startDate: Date
    private var mutantTestingStartDate: Date?
    private var outputLines: [String] = []
    private var partialOutputLine = ""
    /// `true` after the first `q`. A second `q` stops the run.
    private var isAskingToQuit = false
    /// The panel under the progress: the running log, or the survived mutants with a diff.
    private var lowerView = LowerView.log
    private var survivors: [MutationTestOutcome.Mutation] = []
    private var selectedSurvivor = 0
    private var diffs: [Int: [(text: String, color: Int16?)]] = [:]
    /// `true` when the run has ended. The screen then stays open until `q`, so that the survivors can be read.
    private var isFinished = false
    private let closeRequested = DispatchSemaphore(value: 0)

    private enum LowerView {
        case log
        case survivors
    }

    /// The parameters after `options` let tests show the same screen on each run: a fixed project, version,
    /// time zone and clock.
    init(
        notificationCenter: NotificationCenter,
        options: Run.Options,
        projectPath: String = FileManager.default.currentDirectoryPath,
        configuration: MuterConfiguration? = nil,
        muterVersion: String = version,
        timeZone: TimeZone = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.notificationCenter = notificationCenter
        self.options = options
        self.projectPath = projectPath
        self.muterVersion = muterVersion
        self.timeZone = timeZone
        self.now = now
        startDate = now()

        let base = options.configurationURL?.path ?? projectPath
        configurationPath = base.hasSuffix(MuterConfiguration.extension)
            ? base
            : "\(base)/\(MuterConfiguration.fileNameWithExtension)"
        self.configuration = configuration ?? FileManager.default.contents(atPath: configurationPath)
            .flatMap { try? MuterConfiguration(from: $0) }
    }

    /// Opens the dashboard. Returns `false`, and changes nothing, when the standard output is not a
    /// terminal, for example in CI or when the output goes to a file.
    @discardableResult
    func start() -> Bool {
        guard isatty(STDOUT_FILENO) == 1, Self.active == nil else {
            return false
        }

        fflush(stdout)
        terminalDescriptor = dup(STDOUT_FILENO)
        savedStandardOutput = dup(STDOUT_FILENO)
        savedStandardError = dup(STDERR_FILENO)
        terminalFile = fdopen(terminalDescriptor, "w")

        setlocale(LC_ALL, "")
        screen = newterm(nil, terminalFile, stdin)
        guard screen != nil else {
            return false
        }
        set_term(screen)
        cbreak()
        noecho()
        curs_set(0)
        setUpColors()

        nodelay(stdscr, true)
        keypad(stdscr, true)
        captureOutput()
        observeMutationTesting()
        handleInterruptions()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.readKeys()
            self?.draw()
        }
        timer.resume()
        self.timer = timer

        Self.active = self
        atexit { TerminalDashboard.active?.stop() }
        return true
    }

    /// Sets the color pairs of the current screen. The logo gets its pairs here too, because each screen
    /// has its own pairs.
    private func setUpColors() {
        if has_colors() {
            start_color()
            use_default_colors()
            init_pair(Color.killed, Int16(COLOR_GREEN), -1)
            init_pair(Color.survived, Int16(COLOR_RED), -1)
            init_pair(Color.timeout, Int16(COLOR_YELLOW), -1)
            init_pair(Color.buildError, Int16(COLOR_MAGENTA), -1)
            init_pair(Color.title, Int16(COLOR_BLACK), Int16(COLOR_CYAN))
            init_pair(Color.dim, Int16(COLOR_CYAN), -1)
            init_pair(Color.border, Int16(COLOR_BLUE), -1)
        }
        logoLines = Self.logo()
    }

    // MARK: - Testing

    /// Draws the dashboard on a screen that is not shown, at a size, and returns the text of each row,
    /// without the spaces at the end. Tests use it to snapshot the screen.
    func screenText(rows: Int, columns: Int) -> [String] {
        queue.sync { () -> [String] in
            // ncurses needs a UTF-8 locale for the box-drawing characters.
            let previousLocale = String(cString: setlocale(LC_CTYPE, nil))
            setlocale(LC_CTYPE, "en_US.UTF-8")
            defer { setlocale(LC_CTYPE, previousLocale) }

            guard let output = fopen("/dev/null", "w"), let input = fopen("/dev/null", "r") else {
                return []
            }
            defer {
                fclose(output)
                fclose(input)
            }
            var terminalType = Array("xterm-256color".utf8CString)
            guard let screen = newterm(&terminalType, output, input) else {
                return []
            }
            self.screen = screen
            set_term(screen)
            setUpColors()
            resizeterm(Int32(rows), Int32(columns))
            draw()

            // A cell can hold a character of up to 4 bytes in UTF-8.
            var buffer = [CChar](repeating: 0, count: columns * 4 + 1)
            let lines = (0 ..< rows).map { row in
                buffer.withUnsafeMutableBufferPointer { pointer in
                    pointer.update(repeating: 0)
                    _ = mvinnstr(Int32(row), 0, pointer.baseAddress, Int32(pointer.count - 1))
                }
                let text = String(cString: buffer)
                return String(text.reversed().drop { $0 == " " }.reversed())
            }

            endwin()
            delscreen(screen)
            self.screen = nil
            return lines
        }
    }

    /// Acts on a key as if it was pressed on the terminal. For tests.
    func press(_ key: Int32) {
        queue.sync { handle(key: key) }
    }

    /// Acts on text as if Muter printed it. For tests.
    func receiveOutput(_ text: String) {
        queue.sync { appendOutput(text) }
    }

    /// Waits until the dashboard has handled the notifications that were posted before. For tests.
    func waitForNotifications() {
        queue.sync {}
    }

    /// Closes the screen, gives the standard output back to the terminal, and prints the end of what
    /// Muter printed: the report, or the error that stopped the run.
    static func stop() {
        active?.stop()
    }

    private func stop(interruptedBy signalNumber: Int32? = nil) {
        guard screen != nil else {
            return
        }
        // After a run that ended, the screen stays until `q` or Ctrl-C. After an error, it closes at once.
        if signalNumber == nil, queue.sync(execute: { isFinished }) {
            closeRequested.wait()
        }
        Self.active = nil

        timer?.cancel()
        observers.forEach(notificationCenter.removeObserver)

        // Pointing the standard output back to the terminal closes the pipe, so the reader gets all of it.
        fflush(stdout)
        fflush(stderr)
        dup2(savedStandardOutput, STDOUT_FILENO)
        dup2(savedStandardError, STDERR_FILENO)
        _ = outputReaderFinished.wait(timeout: .now() + 2)

        let lines: [String] = queue.sync {
            endwin()
            delscreen(screen)
            screen = nil
            if !partialOutputLine.isEmpty {
                outputLines.append(partialOutputLine)
            }
            return outputLines
        }

        if signalNumber != nil {
            let summary = queue.sync {
                let killed = (outcomes[.failed] ?? 0) + (outcomes[.runtimeError] ?? 0)
                return "Muter stopped after \(testedMutants) of \(mutantCount) mutants: \(killed) killed, "
                    + "\(outcomes[.passed] ?? 0) survived, \(outcomes[.timeout] ?? 0) timed out. There is no report."
            }
            print(summary)
            return
        }

        let endOfRun = lines.lastIndex { $0.contains("Muter finished running") || $0.contains("Muter has encountered an error") }
        let summary = endOfRun.map { Array(lines[$0...]) } ?? Array(lines.suffix(40))
        print(summary.joined(separator: "\n"))
    }

    // MARK: - Input

    /// During the run, `q` asks to stop it, and a second `q` stops it. Any other key cancels the question.
    /// After the run, `q` closes the screen. `l` shows the running log, `s` the survivors, Tab switches
    /// between them, and the arrow keys or `j` and `k` select a survivor.
    private func readKeys() {
        var key = getch()
        while key != ERR {
            handle(key: key)
            key = getch()
        }
    }

    private func handle(key: Int32) {
        do {
            let character = key < 256 ? Character(UnicodeScalar(UInt8(truncatingIfNeeded: key))) : nil
            switch (key, character) {
            case (_, "q"?), (_, "Q"?):
                if isFinished {
                    closeRequested.signal()
                } else if isAskingToQuit {
                    // The same as Ctrl-C: the signal goes to Muter and to the test processes it started.
                    kill(0, SIGINT)
                }
                isAskingToQuit = !isFinished
            case (_, "s"?), (_, "S"?):
                lowerView = .survivors
                isAskingToQuit = false
            case (_, "l"?), (_, "L"?):
                lowerView = .log
                isAskingToQuit = false
            case (_, "\t"?):
                lowerView = lowerView == .log ? .survivors : .log
                isAskingToQuit = false
            case (KEY_UP, _), (_, "k"?):
                selectedSurvivor = max(0, selectedSurvivor - 1)
                isAskingToQuit = false
            case (KEY_DOWN, _), (_, "j"?):
                selectedSurvivor = max(0, min(survivors.count - 1, selectedSurvivor + 1))
                isAskingToQuit = false
            default:
                isAskingToQuit = false
            }
        }
    }

    /// Without the dashboard, Ctrl-C stops Muter at once. With it, the terminal would stay in the state that
    /// ncurses set. So the dashboard closes the screen first, and then stops Muter with the same signal.
    /// The handler is a function, not `SIG_IGN`, so the test processes that Muter starts still stop on Ctrl-C.
    private func handleInterruptions() {
        var descriptors: [Int32] = [0, 0]
        pipe(&descriptors)
        signalPipeWriteEnd = descriptors[1]
        let readEnd = descriptors[0]

        for signalNumber in [SIGINT, SIGTERM, SIGHUP] {
            signal(signalNumber) { received in
                var number = UInt8(truncatingIfNeeded: received)
                _ = Darwin.write(signalPipeWriteEnd, &number, 1)
            }
        }

        Thread { [weak self] in
            var number: UInt8 = 0
            guard read(readEnd, &number, 1) == 1 else { return }
            let signalNumber = Int32(number)
            // After the run, Ctrl-C closes the screen like `q`, and Muter prints the report.
            if let self, queue.sync(execute: { self.isFinished }) {
                closeRequested.signal()
                return
            }
            self?.stop(interruptedBy: signalNumber)
            signal(signalNumber, SIG_DFL)
            // Not `raise`: it signals only this thread, which can block the signal, as the threads of Swift
            // concurrency do. The signal to the process goes to a thread that does not block it.
            kill(getpid(), signalNumber)
        }.start()
    }

    private func captureOutput() {
        var descriptors: [Int32] = [0, 0]
        pipe(&descriptors)
        dup2(descriptors[1], STDOUT_FILENO)
        dup2(descriptors[1], STDERR_FILENO)
        close(descriptors[1])
        // Output to a pipe is fully buffered. Line buffering shows each line in the pane when Muter prints it.
        setvbuf(stdout, nil, _IOLBF, 0)

        let readEnd = descriptors[0]
        Thread { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(readEnd, &buffer, buffer.count)
                guard count > 0 else { break }
                let text = String(decoding: buffer[0 ..< count], as: UTF8.self)
                self?.queue.async { self?.appendOutput(text) }
            }
            close(readEnd)
            self?.queue.async { self?.outputReaderFinished.signal() }
        }.start()
    }

    private func appendOutput(_ text: String) {
        let parts = (partialOutputLine + text).split(separator: "\n", omittingEmptySubsequences: false)
        partialOutputLine = String(parts.last ?? "")
        // The dashboard shows the progress, so the lines of the text progress bar are left out.
        let lines = parts.dropLast().map { Self.withoutEscapeSequences(String($0)) }.filter {
            !$0.hasPrefix("Inserting mutant") && !$0.hasPrefix("Percentage complete")
        }
        outputLines.append(contentsOf: lines)
        if outputLines.count > 2000 {
            outputLines.removeFirst(outputLines.count - 2000)
        }

        for line in lines {
            if !isPastBanner {
                isPastBanner = line.hasPrefix("+-----") && line.hasSuffix("-----+")
                continue
            }
            let text = Self.oneCellWide(line)
            if !text.isEmpty, text != "+-----------------+" {
                appendLog(text, color: nil)
            }
        }
    }

    /// Internal, so that tests can send notifications without a terminal.
    func observeMutationTesting() {
        let handlers: [(Notification.Name, (Notification) -> Void)] = [
            (.projectCopyStarted, { [unowned self] _ in phase = "Copying the project" }),
            (.projectCopyFinished, { [unowned self] notification in
                mutatedProjectPath = notification.object as? String
            }),
            (.projectCoverageDiscoveryStarted, { [unowned self] _ in phase = "Gathering coverage" }),
            (.sourceFileDiscoveryStarted, { [unowned self] _ in phase = "Discovering Swift files" }),
            (.sourceFileDiscoveryFinished, { [unowned self] notification in
                swiftFileCount = (notification.object as? [String])?.count
            }),
            (.mutationsDiscoveryStarted, { [unowned self] _ in phase = "Finding mutants" }),
            (.mutationsDiscoveryFinished, { [unowned self] notification in
                let mappings = notification.object as? [SchemataMutationMapping] ?? []
                fileCount = mappings.count
                mutantCount = mappings.reduce(0) { $0 + $1.mutationSchemata.count }
            }),
            (.mutationTestingStarted, { [unowned self] _ in phase = "Building and running the baseline" }),
            (.newTestLogAvailable, { [unowned self] notification in
                guard (notification.object as? MutationTestLog)?.mutationPoint == nil else { return }
                phase = "Testing mutants"
                mutantTestingStartDate = now()
            }),
            (.newMutationTestOutcomeAvailable, { [unowned self] notification in
                guard let mutation = notification.object as? MutationTestOutcome.Mutation else { return }
                testedMutants += 1
                outcomes[mutation.testSuiteOutcome, default: 0] += 1
                if mutation.testSuiteOutcome == .passed {
                    survivors.append(mutation)
                }
                let (symbol, color) = Self.style(of: mutation.testSuiteOutcome)
                let location = "\(mutation.point.fileName):\(mutation.point.position.line)"
                let result = Self.shortResult(of: mutation.testSuiteOutcome).padding(toLength: 11, withPad: " ", startingAt: 0)
                appendLog(
                    "\(symbol) \(result)\(location)  \(mutation.point.mutationOperatorId.rawValue)",
                    color: color
                )
            }),
            (.baselineTestFailed, { [unowned self] _ in phase = "The baseline run failed" }),
            (.mutationTestingFinished, { [unowned self] _ in
                phase = "Finished"
                isFinished = true
            }),
        ]

        observers = handlers.map { name, handler in
            notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
                self?.queue.async {
                    handler(notification)
                    self?.draw()
                }
            }
        }
    }

    // MARK: - Drawing

    private func draw() {
        guard screen != nil else { return }
        resizeIfNeeded()
        erase()

        let rows = Int(LINES)
        let columns = Int(COLS)
        let layout = Layout(rows: rows, columns: columns, logoHeight: logoLines.count)

        switch layout {
        case .tooSmall:
            let message = "Make the terminal at least \(Layout.minimumColumns) x \(Layout.minimumRows) for the Muter dashboard (now \(columns) x \(rows))."
            let lines = Self.wrap(message, width: columns)
            for (row, line) in lines.enumerated() {
                write(row, 0, line)
            }
            write(lines.count, 0, "q quit")

        case .oneColumn:
            let progressBottom = 8
            drawFrame(rows: rows, columns: columns, divider: nil, logoBottom: nil, progressBottom: progressBottom)
            drawProgress(top: 1, left: 2, width: columns - 4)
            drawLowerPanel(top: progressBottom + 1, bottom: rows - 2, left: 2, width: columns - 4)
            drawFooter(row: rows - 1, columns: columns)

        case let .twoColumns(divider, logo):
            let lines: [[(text: String, color: Int16?)]] = switch logo {
            case .full: logoLines
            case .lettersOnly: Array(logoLines.suffix(Layout.letterRows))
            case .hidden: []
            }
            let logoBottom = lines.isEmpty ? nil : 1 + lines.count + 3
            let progressBottom = 8
            drawFrame(rows: rows, columns: columns, divider: divider, logoBottom: logoBottom, progressBottom: progressBottom)
            if !lines.isEmpty {
                drawLogo(lines, top: 1, left: 1, width: divider - 1)
            }
            drawProject(top: (logoBottom ?? 0) + 1, bottom: rows - 2, left: 2, width: divider - 3)
            drawProgress(top: 1, left: divider + 2, width: columns - divider - 4)
            drawLowerPanel(top: progressBottom + 1, bottom: rows - 2, left: divider + 2, width: columns - divider - 4)
            drawFooter(row: rows - 1, columns: columns)
        }
        refresh()
    }

    /// What the dashboard shows at a terminal size. It is chosen again at each draw, so the layout follows
    /// a resize of the terminal: first the logo goes, then its letters, then the left column.
    enum Layout: Equatable {
        enum Logo { case full, lettersOnly, hidden }

        case tooSmall
        /// Progress and running log only.
        case oneColumn
        /// Logo and project on the left of `divider`, progress and running log on the right.
        case twoColumns(divider: Int, logo: Logo)

        static let minimumColumns = 50
        static let minimumRows = 12
        /// The rows of the "MUTER" letters at the end of the logo.
        static let letterRows = 5
        static let logoWidth = 50
        /// The project panel needs about this many rows to show its settings.
        static let projectRows = 14

        init(rows: Int, columns: Int, logoHeight: Int) {
            guard rows >= Self.minimumRows, columns >= Self.minimumColumns else {
                self = .tooSmall
                return
            }
            guard columns >= 100, rows >= 20 else {
                self = .oneColumn
                return
            }

            let divider = max(56, columns * 2 / 5)
            // Inside the borders, a logo takes its rows, a blank row, the caption, a blank row and a divider.
            let rowsInside = rows - 2
            let logoFits = divider - 1 >= Self.logoWidth + 2
            let logo: Logo = if logoFits, rowsInside - (logoHeight + 4) >= Self.projectRows {
                .full
            } else if logoFits, rowsInside - (Self.letterRows + 4) >= Self.projectRows {
                .lettersOnly
            } else {
                .hidden
            }
            self = .twoColumns(divider: divider, logo: logo)
        }
    }

    private func drawFrame(rows: Int, columns: Int, divider: Int?, logoBottom: Int?, progressBottom: Int) {
        let line = { (count: Int) in String(repeating: "─", count: max(0, count)) }
        let right = divider ?? 0
        with(Color.border, bold: false) {
            if let divider {
                write(0, 0, "┌" + line(divider - 1) + "┬" + line(columns - divider - 2) + "┐")
                write(rows - 1, 0, "└" + line(divider - 1) + "┴" + line(columns - divider - 2) + "┘")
            } else {
                write(0, 0, "┌" + line(columns - 2) + "┐")
                write(rows - 1, 0, "└" + line(columns - 2) + "┘")
            }
            for row in 1 ..< rows - 1 {
                write(row, 0, "│")
                if let divider { write(row, divider, "│") }
                write(row, columns - 1, "│")
            }
            if let logoBottom, let divider {
                write(logoBottom, 0, "├" + line(divider - 1) + "┤")
            }
            write(progressBottom, right, "├" + line(columns - right - 2) + "┤")
        }
        if divider == nil {
            title("Muter \(muterVersion) · Progress", row: 0, column: 2)
        } else {
            title("Progress", row: 0, column: right + 2)
            title(logoBottom == nil ? "Muter \(muterVersion) · Project" : "Project", row: logoBottom ?? 0, column: 2)
        }
        title(lowerView == .log ? "Running log" : "Survivors (\(survivors.count))", row: progressBottom, column: right + 2)

        let elapsed = " elapsed \(Self.duration(now().timeIntervalSince(startDate))) "
        with(Color.dim, bold: false) { write(0, columns - elapsed.count - 2, elapsed) }
    }

    private func title(_ text: String, row: Int, column: Int) {
        with(Color.dim, bold: true) { write(row, column, " \(text) ") }
    }

    private func drawLogo(_ logo: [[(text: String, color: Int16?)]], top: Int, left: Int, width: Int) {
        let logoWidth = logo.map { $0.reduce(0) { $0 + $1.text.count } }.max() ?? 0
        let start = left + max(0, (width - logoWidth) / 2)
        for (index, segments) in logo.enumerated() {
            var column = start
            for segment in segments {
                with(segment.color, bold: false) { write(top + index, column, segment.text) }
                column += segment.text.count
            }
        }
        let caption = "Muter \(muterVersion) · mutation testing for Swift"
        with(nil, bold: true) { write(top + logo.count + 1, left + max(0, (width - caption.count) / 2), caption) }
    }

    private func drawProject(top: Int, bottom: Int, left: Int, width: Int) {
        var row = top
        func field(_ label: String, _ value: String, color: Int16? = nil, bold: Bool = false) {
            guard row <= bottom else { return }
            with(Color.dim, bold: false) { write(row, left, label) }
            let valueWidth = width - 15
            let lines = Self.wrap(value, width: valueWidth)
            for (index, line) in lines.enumerated() where row <= bottom {
                with(color, bold: bold) { write(row, left + 15, index == 0 ? line : line) }
                if index < lines.count - 1 { row += 1 }
            }
            row += 1
        }
        func heading(_ text: String) {
            guard row <= bottom else { return }
            with(Color.dim, bold: true) { write(row, left, text) }
            row += 1
        }

        let valueWidth = width - 15
        field("Folder", Self.shortened(projectPath, width: valueWidth))
        field("Configuration", Self.shortened(configurationPath, width: valueWidth))
        if let configuration {
            let executable = URL(fileURLWithPath: configuration.testCommandExecutable).lastPathComponent
            field("Test command", ([executable] + configuration.testCommandArguments).joined(separator: " "))
            field("Build system", configuration.buildSystem.rawValue)
            field(
                "Timeout",
                configuration.testSuiteTimeout.map { "\(Self.number($0)) s for each mutant" }
                    ?? "3 x the baseline run, at least 10 s"
            )
            field("Workers", "\(configuration.mutationTestWorkers ?? 1)")
            field("Excluded", "\(configuration.excludeFileList.count) paths, \(configuration.excludeCallList.count) calls")
        } else {
            field("Test command", "could not read the configuration")
        }
        field("Operators", options.mutationOperatorsList.count == MutationOperator.Id.allCases.count
            ? "all \(options.mutationOperatorsList.count)"
            : options.mutationOperatorsList.map(\.rawValue).joined(separator: ", "))
        field("Coverage", options.skipCoverage ? "skipped" : "used to choose files")
        if let mutatedProjectPath {
            field("Mutated copy", Self.shortened(mutatedProjectPath, width: valueWidth))
        }

        row += 1
        heading("This run")
        if let swiftFileCount {
            field("Swift files", "\(swiftFileCount)")
        }
        if mutantCount > 0 {
            field("Mutants", "\(mutantCount) in \(fileCount) files")
        }
        field("Started", startTime)
        if let mutantTestingStartDate, testedMutants > 0 {
            let average = now().timeIntervalSince(mutantTestingStartDate) / Double(testedMutants)
            field("Each mutant", "about \(Self.number(average)) s")
        }
    }

    private func drawProgress(top: Int, left: Int, width: Int) {
        with(nil, bold: true) { write(top, left, phase) }

        let fraction = mutantCount == 0 ? 0 : Double(testedMutants) / Double(mutantCount)
        let barWidth = max(10, width)
        let filled = Int(Double(barWidth) * fraction)
        with(Color.killed, bold: false) { write(top + 2, left, String(repeating: "█", count: filled)) }
        with(Color.dim, bold: false) { write(top + 2, left + filled, String(repeating: "░", count: barWidth - filled)) }
        write(top + 3, left, "\(testedMutants) of \(mutantCount) mutants  \(Int(fraction * 100))%")
        let estimate = estimate()
        write(top + 3, left + width - estimate.count, estimate)

        let killed = (outcomes[.failed] ?? 0) + (outcomes[.runtimeError] ?? 0)
        let counters: [(String, Int, Int16?)] = [
            ("killed", killed, Color.killed),
            ("survived", outcomes[.passed] ?? 0, Color.survived),
            ("timed out", outcomes[.timeout] ?? 0, Color.timeout),
            ("build errors", outcomes[.buildError] ?? 0, Color.buildError),
        ]
        var column = left
        for (title, count, color) in counters {
            let text = "\(count) \(title)"
            with(color, bold: true) { write(top + 5, column, text) }
            column += text.count + 3
        }
        let detected = killed + (outcomes[.timeout] ?? 0)
        let scored = detected + (outcomes[.passed] ?? 0)
        if scored > 0 {
            let score = "score \(detected * 100 / scored)%"
            with(nil, bold: true) { write(top, left + width - score.count, score) }
        }
    }

    private func drawLowerPanel(top: Int, bottom: Int, left: Int, width: Int) {
        switch lowerView {
        case .log: drawLog(top: top, bottom: bottom, left: left, width: width)
        case .survivors: drawSurvivors(top: top, bottom: bottom, left: left, width: width)
        }
    }

    /// A list of the survived mutants, and under it the diff of the selected one: the lines of the
    /// original file around the mutant, with the removed lines in red and the added lines in green.
    private func drawSurvivors(top: Int, bottom: Int, left: Int, width: Int) {
        guard !survivors.isEmpty else {
            with(Color.dim, bold: false) { write(top, left, "No mutant has survived yet.") }
            return
        }
        selectedSurvivor = min(selectedSurvivor, survivors.count - 1)

        let height = bottom - top + 1
        let listHeight = min(survivors.count, max(3, height / 3))
        let first = min(max(0, selectedSurvivor - listHeight + 1), survivors.count - listHeight)
        for (offset, index) in (first ..< first + listHeight).enumerated() {
            let mutation = survivors[index]
            let text = "\(index == selectedSurvivor ? ">" : " ") \(mutation.point.fileName):\(mutation.point.position.line)  "
                + mutation.point.mutationOperatorId.rawValue
            let attributes = index == selectedSurvivor ? Attribute.reverse : 0
            attron(attributes)
            write(top + offset, left, text.padding(toLength: width, withPad: " ", startingAt: 0))
            attroff(attributes)
        }

        var row = top + listHeight
        with(Color.border, bold: false) { write(row, left, String(repeating: "─", count: width)) }
        row += 1

        let mutation = survivors[selectedSurvivor]
        with(nil, bold: true) { write(row, left, "\(mutation.relativePath):\(mutation.point.position.line)") }
        row += 1
        with(Color.dim, bold: false) {
            write(row, left, "\(mutation.point.mutationOperatorId.rawValue): \(mutation.snapshot.description)")
        }
        row += 2

        let diff = diffs[selectedSurvivor] ?? Self.diff(of: mutation)
        diffs[selectedSurvivor] = diff
        for line in diff where row <= bottom {
            with(line.color, bold: false) { write(row, left, String(line.text.prefix(width))) }
            row += 1
        }
    }

    /// The lines around the mutant in the original file, before and after the mutation. Without the range
    /// of the mutant, for example from an older test plan, only the code before and after.
    static func diff(of mutation: MutationTestOutcome.Mutation) -> [(text: String, color: Int16?)] {
        let fallback: [(text: String, color: Int16?)] = [
            ("- \(mutation.snapshot.before)", Color.survived),
            ("+ \(mutation.snapshot.after)", Color.killed),
        ]
        guard let range = mutation.range,
              let replacement = mutation.replacement,
              let data = FileManager.default.contents(atPath: mutation.originalProjectPath)
        else {
            return fallback
        }

        // `utf8Offset` counts in the prepared source, which can have more lines than the file. The line and
        // the column (in UTF-8 bytes, from 1) are those of the original file, so the offsets come from them.
        let bytes = [UInt8](data)
        var lineStarts = [0]
        for (index, byte) in bytes.enumerated() where byte == UInt8(ascii: "\n") {
            lineStarts.append(index + 1)
        }
        func offset(_ position: MutationPosition) -> Int? {
            guard position.line >= 1, position.line <= lineStarts.count else { return nil }
            return lineStarts[position.line - 1] + position.column - 1
        }
        guard let start = offset(range.start), let end = offset(range.end),
              start >= 0, start <= end, end <= bytes.count
        else {
            return fallback
        }

        let lines = { (bytes: [UInt8]) in
            String(decoding: bytes, as: UTF8.self).components(separatedBy: "\n")
                .map { oneCellWide($0.replacingOccurrences(of: "\t", with: "    "), trimming: false) }
        }
        let original = lines(bytes)
        let mutated = lines(Array(bytes[..<start]) + Array(replacement.utf8) + Array(bytes[end...]))

        // Lines are counted from 1. The mutated file has the same lines before and after the change.
        let firstChanged = String(decoding: bytes[..<start], as: UTF8.self).components(separatedBy: "\n").count
        let lastChanged = String(decoding: bytes[..<end], as: UTF8.self).components(separatedBy: "\n").count
        let addedCount = (lastChanged - firstChanged + 1) + (mutated.count - original.count)
        guard firstChanged >= 1, lastChanged <= original.count, addedCount >= 0,
              firstChanged - 1 + addedCount <= mutated.count
        else {
            return fallback
        }

        let numberWidth = String(lastChanged + 3).count
        func line(_ marker: String, _ number: Int, _ text: String) -> String {
            "\(marker) \(String(number).leftPadded(to: numberWidth)) │ \(text)"
        }

        var result: [(text: String, color: Int16?)] = []
        for number in max(1, firstChanged - 3) ..< firstChanged {
            result.append((line(" ", number, original[number - 1]), nil))
        }
        for number in firstChanged ... lastChanged {
            result.append((line("-", number, original[number - 1]), Color.survived))
        }
        for offset in 0 ..< addedCount {
            result.append((line("+", firstChanged + offset, mutated[firstChanged - 1 + offset]), Color.killed))
        }
        for number in (lastChanged + 1) ..< min(original.count, lastChanged + 3) + 1 where number <= original.count {
            result.append((line(" ", number, original[number - 1]), nil))
        }
        return result
    }

    /// The newest lines that fit. A long line continues on the next rows, two spaces in.
    private func drawLog(top: Int, bottom: Int, left: Int, width: Int) {
        let height = max(0, bottom - top + 1)
        var rows: [(text: String, color: Int16?)] = []
        for entry in logEntries.reversed() {
            let wrapped = Self.wrap(entry.text, width: width, indent: 2)
            rows.insert(contentsOf: wrapped.map { ($0, entry.color) }, at: 0)
            if rows.count >= height { break }
        }
        for (index, line) in rows.suffix(height).enumerated() {
            with(line.color, bold: false) { write(top + index, left, line.text) }
        }
    }

    private func drawFooter(row: Int, columns: Int) {
        if isAskingToQuit {
            with(Color.title, bold: true) {
                write(row, 2, " Stop the run? Press q again to stop, any other key to go on. ")
            }
            return
        }

        let keys: [(key: String, action: String)] = [
            ("q", isFinished ? "close and show the report" : "quit"),
            ("l", "log"),
            ("s", "survivors"),
            ("↑↓", "select"),
        ]
        var column = 2
        if isFinished {
            with(Color.title, bold: true) { write(row, column, " Finished ") }
            column += 11
        }
        for (key, action) in keys {
            with(Color.dim, bold: true) { write(row, column, " \(key)") }
            column += key.count + 1
            with(Color.dim, bold: false) { write(row, column, " \(action) ") }
            column += action.count + 2
        }
    }

    private func appendLog(_ text: String, color: Int16?) {
        logEntries.append((text, color))
        if logEntries.count > 1000 {
            logEntries.removeFirst(logEntries.count - 1000)
        }
    }

    private var startTime: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.timeZone = timeZone
        return formatter.string(from: startDate)
    }

    /// Muter's logo, with the colors of its escape sequences. Each segment keeps the 256-color index of
    /// the logo as a color pair, or a basic color when the terminal has fewer colors.
    private static func logo() -> [[(text: String, color: Int16?)]] {
        var pairs: [Int: Int16] = [:]
        func pair(for color: Int) -> Int16? {
            guard has_colors() else { return nil }
            if let existing = pairs[color] { return existing }
            let number = Int16(20 + pairs.count)
            let foreground: Int16 = COLORS >= 256
                ? Int16(color)
                : Int16([196: COLOR_RED, 59: COLOR_WHITE, 145: COLOR_WHITE][color] ?? COLOR_GREEN)
            init_pair(number, foreground, -1)
            pairs[color] = number
            return number
        }

        // A color holds until the next escape sequence, also on the next lines: the letters of the logo
        // set red once, on their first line.
        var color: Int16?
        return muterLogoForTerminal.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            var segments: [(text: String, color: Int16?)] = []
            for (index, part) in line.components(separatedBy: "\u{1B}[").enumerated() {
                var text = part
                if index > 0, let end = part.firstIndex(of: "m") {
                    let code = part[..<end]
                    if code.hasPrefix("38;5;"), let value = Int(code.dropFirst(5)) {
                        color = value == 16 ? nil : pair(for: value)
                    } else if code == "0" {
                        color = nil
                    }
                    text = String(part[part.index(after: end)...])
                }
                let cleaned = oneCellWide(text, trimming: false)
                if !cleaned.isEmpty {
                    segments.append((cleaned, color))
                }
            }
            return segments
        }
        .filter { segments in !segments.allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    /// Only characters one cell wide. ncurses counts each character as one cell. An emoji takes two cells
    /// on the terminal, and a combining mark takes none, so the text after it would be in the wrong place.
    static func oneCellWide(_ line: String, trimming: Bool = true) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in line.unicodeScalars {
            if scalar.value == 0xFE0F {
                // The variation selector shows the character before it as an emoji, two cells wide.
                if let last = scalars.last, last.properties.isEmoji {
                    scalars.removeLast()
                }
                continue
            }
            if !scalar.properties.isEmojiPresentation, scalar.properties.generalCategory != .nonspacingMark {
                scalars.append(scalar)
            }
        }
        let text = String(scalars)
        return trimming ? text.trimmingCharacters(in: .whitespaces) : text
    }

    static func wrap(_ text: String, width: Int, indent: Int = 0) -> [String] {
        guard width > 0, text.count > width else { return [text] }
        if indent > 0 {
            let first = wrap(text, width: width)
            guard first.count > 1 else { return first }
            let rest = wrap(first.dropFirst().joined(separator: " "), width: width - indent)
            return [first[0]] + rest.map { String(repeating: " ", count: indent) + $0 }
        }
        // Breaks at the last space that fits, and keeps the other spaces, so that columns stay aligned.
        var lines: [String] = []
        var rest = Substring(text)
        while rest.count > width {
            let head = rest.prefix(width + 1)
            if let space = head.lastIndex(of: " "), let end = head[..<space].lastIndex(where: { $0 != " " }) {
                lines.append(String(rest[...end]))
                rest = rest[rest.index(after: space)...].drop { $0 == " " }
            } else {
                lines.append(String(rest.prefix(width)))
                rest = rest.dropFirst(width)
            }
        }
        lines.append(String(rest))
        return lines
    }

    static func shortened(_ path: String, width: Int) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
        return path.count <= width ? path : "…" + path.suffix(max(0, width - 1))
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%.1f", value)
    }

    private func estimate() -> String {
        guard let start = mutantTestingStartDate, testedMutants > 0, testedMutants < mutantCount else {
            return ""
        }
        let perMutant = now().timeIntervalSince(start) / Double(testedMutants)
        return "about \(Self.duration(perMutant * Double(mutantCount - testedMutants))) left"
    }

    private func resizeIfNeeded() {
        var size = winsize()
        guard ioctl(terminalDescriptor, TIOCGWINSZ, &size) == 0 else { return }
        let current = (rows: Int(size.ws_row), columns: Int(size.ws_col))
        if current != lastSize {
            lastSize = current
            resizeterm(Int32(current.rows), Int32(current.columns))
        }
    }

    /// Clips by characters: `mvaddnstr` counts bytes, and cuts characters such as `░` that take 3 bytes.
    private func write(_ row: Int, _ column: Int, _ text: String) {
        let width = Int(COLS) - column
        guard row >= 0, row < Int(LINES), width > 0 else { return }
        mvaddstr(Int32(row), Int32(column), String(text.prefix(width)))
    }

    private func with(_ color: Int16?, bold: Bool, _ draw: () -> Void) {
        let attributes = (color.map { Int32($0) << 8 } ?? 0) | (bold ? Attribute.bold : 0)
        attron(attributes)
        draw()
        attroff(attributes)
    }

    private static func style(of outcome: TestSuiteOutcome) -> (String, Int16?) {
        switch outcome {
        case .failed, .runtimeError: return ("✔", Color.killed)
        case .passed: return ("✘", Color.survived)
        case .timeout: return ("T", Color.timeout)
        case .buildError: return ("!", Color.buildError)
        case .noCoverage, .ignored: return ("-", Color.dim)
        }
    }

    private static func shortResult(of outcome: TestSuiteOutcome) -> String {
        switch outcome {
        case .failed, .runtimeError: return "killed"
        case .passed: return "survived"
        case .timeout: return "timed out"
        case .buildError: return "build error"
        case .noCoverage: return "no coverage"
        case .ignored: return "ignored"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return total >= 60 ? "\(total / 60)m \(total % 60)s" : "\(total)s"
    }

    static func withoutEscapeSequences(_ line: String) -> String {
        line.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\u{1B}", with: "")
    }

    enum Color {
        static let killed: Int16 = 1
        static let survived: Int16 = 2
        static let timeout: Int16 = 3
        static let buildError: Int16 = 4
        static let title: Int16 = 5
        static let dim: Int16 = 6
        static let border: Int16 = 7
    }

    /// `A_BOLD` is a C macro that Swift does not import.
    private enum Attribute {
        static let bold: Int32 = 1 << 21
        static let reverse: Int32 = 1 << 18
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        String(repeating: " ", count: max(0, width - count)) + self
    }
}
#endif

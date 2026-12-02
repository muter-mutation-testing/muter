#if os(macOS)
import Darwin
import Darwin.ncurses
import Foundation

/// Proof of concept: a full-screen ncurses view of a mutation run, started with `muter run --tui`.
///
/// The dashboard listens to the notifications that the `Logger` also listens to, so the mutation steps
/// do not change. It draws on the terminal through a copy of the standard output, and sends the standard
/// output and standard error of Muter into a pipe. The lines that Muter prints go to the "Output" pane.
/// When the run ends, the dashboard closes the screen and prints the report as usual.
///
/// The macOS SDK marks the ncurses functions as available from macOS 15. On older systems, `--tui` keeps
/// the normal output.
/// The write end of the pipe that the signal handler writes to. A signal handler can only call a few
/// functions safely, so it writes the signal number, and a thread does the rest.
private var signalPipeWriteEnd: Int32 = -1

@available(macOS 15, *)
final class TerminalDashboard {
    /// The dashboard of this process, so that `atexit` can close the screen when Muter exits on an error.
    private static var active: TerminalDashboard?

    private let queue = DispatchQueue(label: "muter.terminal-dashboard")
    private let notificationCenter: NotificationCenter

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
    private var recentMutants: [(point: MutationPoint, outcome: TestSuiteOutcome)] = []
    private let startDate = Date()
    private var mutantTestingStartDate: Date?
    private var outputLines: [String] = []
    private var partialOutputLine = ""
    /// `true` after the first `q`. A second `q` stops the run.
    private var isAskingToQuit = false

    init(notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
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
        if has_colors() {
            start_color()
            use_default_colors()
            init_pair(Color.killed, Int16(COLOR_GREEN), -1)
            init_pair(Color.survived, Int16(COLOR_RED), -1)
            init_pair(Color.timeout, Int16(COLOR_YELLOW), -1)
            init_pair(Color.buildError, Int16(COLOR_MAGENTA), -1)
            init_pair(Color.title, Int16(COLOR_BLACK), Int16(COLOR_CYAN))
            init_pair(Color.dim, Int16(COLOR_CYAN), -1)
        }

        nodelay(stdscr, true)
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

    /// Closes the screen, gives the standard output back to the terminal, and prints the end of what
    /// Muter printed: the report, or the error that stopped the run.
    static func stop() {
        active?.stop()
    }

    private func stop(interruptedBy signalNumber: Int32? = nil) {
        guard screen != nil else {
            return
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

    /// `q` asks to stop the run, and a second `q` stops it. Any other key cancels the question.
    private func readKeys() {
        var key = getch()
        while key != ERR {
            if key == Int32(UInt8(ascii: "q")) || key == Int32(UInt8(ascii: "Q")) {
                if isAskingToQuit {
                    // The same as Ctrl-C: the signal goes to Muter and to the test processes it started.
                    kill(0, SIGINT)
                }
                isAskingToQuit = true
            } else {
                isAskingToQuit = false
            }
            key = getch()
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
        outputLines.append(contentsOf: parts.dropLast().map { Self.withoutEscapeSequences(String($0)) }.filter {
            !$0.hasPrefix("Inserting mutant") && !$0.hasPrefix("Percentage complete")
        })
        if outputLines.count > 2000 {
            outputLines.removeFirst(outputLines.count - 2000)
        }
    }

    private func observeMutationTesting() {
        let handlers: [(Notification.Name, (Notification) -> Void)] = [
            (.projectCopyStarted, { [unowned self] _ in phase = "Copying the project" }),
            (.projectCoverageDiscoveryStarted, { [unowned self] _ in phase = "Gathering coverage" }),
            (.sourceFileDiscoveryStarted, { [unowned self] _ in phase = "Discovering Swift files" }),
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
                mutantTestingStartDate = Date()
            }),
            (.newMutationTestOutcomeAvailable, { [unowned self] notification in
                guard let mutation = notification.object as? MutationTestOutcome.Mutation else { return }
                testedMutants += 1
                outcomes[mutation.testSuiteOutcome, default: 0] += 1
                recentMutants.append((mutation.point, mutation.testSuiteOutcome))
            }),
            (.baselineTestFailed, { [unowned self] _ in phase = "The baseline run failed" }),
            (.mutationTestingFinished, { [unowned self] _ in phase = "Finished" }),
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
        var row = 0

        // Title bar.
        with(Color.title, bold: true) {
            write(row, 0, String(repeating: " ", count: columns))
            write(row, 1, "Muter \(version)  mutation testing")
            let elapsed = "elapsed \(Self.duration(Date().timeIntervalSince(startDate)))"
            write(row, max(0, columns - elapsed.count - 1), elapsed)
        }
        row += 2

        write(row, 2, "Step:")
        with(nil, bold: true) { write(row, 11, phase) }
        row += 1

        // Progress bar.
        let fraction = mutantCount == 0 ? 0 : Double(testedMutants) / Double(mutantCount)
        let barWidth = max(10, min(60, columns - 40))
        let filled = Int(Double(barWidth) * fraction)
        write(row, 2, "Mutants:")
        write(row, 11, "[")
        with(Color.killed, bold: false) { write(row, 12, String(repeating: "█", count: filled)) }
        with(Color.dim, bold: false) { write(row, 12 + filled, String(repeating: "░", count: barWidth - filled)) }
        write(row, 12 + barWidth, "]")
        write(row, 14 + barWidth, "\(testedMutants)/\(mutantCount)  \(Int(fraction * 100))%  \(estimate())")
        row += 2

        // Counters.
        let killed = (outcomes[.failed] ?? 0) + (outcomes[.runtimeError] ?? 0)
        let counters: [(String, Int, Int16?)] = [
            ("Killed", killed, Color.killed),
            ("Survived", outcomes[.passed] ?? 0, Color.survived),
            ("Timed out", outcomes[.timeout] ?? 0, Color.timeout),
            ("Build errors", outcomes[.buildError] ?? 0, Color.buildError),
        ]
        var column = 2
        for (title, count, color) in counters {
            let text = "\(title): \(count)"
            with(color, bold: true) { write(row, column, text) }
            column += text.count + 4
        }
        let detected = killed + (outcomes[.timeout] ?? 0)
        let scored = detected + (outcomes[.passed] ?? 0)
        if scored > 0 {
            with(nil, bold: true) { write(row, column, "Score: \(detected * 100 / scored)%") }
        }
        row += 2

        // Mutants, newest first, and the output of Muter, in the rest of the screen.
        let remaining = rows - row - 2 // The last row is the footer.
        let mutantRows = max(3, remaining / 2)
        let outputRows = max(0, remaining - mutantRows - 1)

        with(Color.dim, bold: true) { write(row, 2, "Tested mutants (\(fileCount) files)") }
        row += 1
        for (point, outcome) in recentMutants.suffix(mutantRows - 1).reversed() {
            let (symbol, color) = Self.style(of: outcome)
            with(color, bold: true) { write(row, 2, symbol) }
            let location = "\(point.fileName):\(point.position.line)"
            write(row, 5, location)
            write(row, 50, point.mutationOperatorId.rawValue)
            with(color, bold: false) { write(row, 82, outcome.asMutationTestOutcome) }
            row += 1
        }

        row = rows - outputRows - 2 // Above the footer.
        with(Color.dim, bold: true) { write(row, 2, "Output") }
        for line in paneLines().suffix(outputRows) {
            row += 1
            write(row, 2, line)
        }

        drawFooter(row: rows - 1, columns: columns)
        refresh()
    }

    private func drawFooter(row: Int, columns: Int) {
        if isAskingToQuit {
            with(Color.title, bold: true) {
                write(row, 0, String(repeating: " ", count: columns))
                write(row, 1, "Stop the run? Press q again to stop, any other key to go on.")
            }
        } else {
            with(Color.dim, bold: false) { write(row, 2, "q quit") }
        }
    }

    /// The lines of the "Output" pane: no logo, no empty lines, and only characters one cell wide.
    /// ncurses counts each character as one cell. An emoji takes two cells on the terminal, and a
    /// combining mark takes none, so the text after it would be in the wrong place.
    private func paneLines() -> [String] {
        let endOfBanner = outputLines.firstIndex { $0.hasPrefix("+-----") && $0.hasSuffix("-----+") }
        let lines = endOfBanner.map { outputLines[($0 + 1)...] } ?? outputLines[...]
        return lines
            .map { line in
                String(String.UnicodeScalarView(line.unicodeScalars.filter { scalar in
                    !scalar.properties.isEmojiPresentation &&
                        scalar.properties.generalCategory != .nonspacingMark &&
                        scalar.value != 0xFE0F
                })).trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    private func estimate() -> String {
        guard let start = mutantTestingStartDate, testedMutants > 0, testedMutants < mutantCount else {
            return ""
        }
        let perMutant = Date().timeIntervalSince(start) / Double(testedMutants)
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

    private static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return total >= 60 ? "\(total / 60)m \(total % 60)s" : "\(total)s"
    }

    private static func withoutEscapeSequences(_ line: String) -> String {
        line.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\u{1B}", with: "")
    }

    private enum Color {
        static let killed: Int16 = 1
        static let survived: Int16 = 2
        static let timeout: Int16 = 3
        static let buildError: Int16 = 4
        static let title: Int16 = 5
        static let dim: Int16 = 6
    }

    /// `A_BOLD` is a C macro that Swift does not import.
    private enum Attribute {
        static let bold: Int32 = 1 << 21
    }
}
#endif

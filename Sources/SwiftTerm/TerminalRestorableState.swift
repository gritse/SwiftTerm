//
//  TerminalRestorableState.swift
//  SwiftTerm
//
//  The state a terminal keeps outside its cells, its colors and its modes,
//  and that a host could not read or set otherwise.
//

/// The state of a terminal that is neither in its cells, nor in its colors,
/// nor in a mode a program can ask for: the character sets, whether the
/// cursor waits to wrap, and for each screen its margins, tab stops, saved
/// cursor and kitty keyboard flags.
///
/// A host that draws a terminal anew from another one (a terminal that ran
/// without a view, for instance) reads this with
/// ``Terminal/restorableState()`` from the one and gives it to the other with
/// ``Terminal/restore(_:)``, or turns it into the escape sequences that set
/// each part.
public struct TerminalRestorableState: Sendable, Equatable {
    /// The character sets designated to G0 to G3, and the one in use.
    public struct CharacterSets: Sendable, Equatable {
        /// The sets designated to G0, G1, G2 and G3, each as the final byte
        /// of the sequence that designates it (`0` for `ESC ( 0`, the DEC
        /// special graphics). `nil` is US ASCII, the set of `ESC ( B`.
        public var designations: [UInt8?]

        /// Which of G0 to G3 is invoked into GL: 0 after SI, 1 after SO, 2
        /// after LS2 and 3 after LS3.
        public var invoked: Int

        /// The set characters are mapped through. It is the one invoked,
        /// except after DECRC, which brings back the set that DECSC saved
        /// without changing the designations.
        public var active: UInt8?

        public init(designations: [UInt8?] = [nil, nil, nil, nil], invoked: Int = 0, active: UInt8? = nil) {
            self.designations = designations
            self.invoked = invoked
            self.active = active
        }
    }

    /// What DECSC saves and DECRC brings back.
    public struct SavedCursor: Sendable, Equatable {
        /// The saved column, 0-based.
        public var x: Int
        /// The saved row on the screen, 0-based.
        public var y: Int
        /// Whether the cursor waited to wrap when it was saved.
        public var pendingWrap: Bool
        /// The saved pen.
        public var attribute: Attribute
        /// The character set in use when the cursor was saved, as in
        /// ``CharacterSets/active``.
        public var characterSet: UInt8?
        /// Whether origin mode (DECOM) was set.
        public var originMode: Bool
        /// Whether left and right margin mode (DECLRMM) was set.
        public var marginMode: Bool
        /// Whether new characters were protected (DECSCA or SPA).
        public var characterProtection: Bool

        public init(
            x: Int,
            y: Int,
            pendingWrap: Bool = false,
            attribute: Attribute,
            characterSet: UInt8? = nil,
            originMode: Bool = false,
            marginMode: Bool = false,
            characterProtection: Bool = false
        ) {
            self.x = x
            self.y = y
            self.pendingWrap = pendingWrap
            self.attribute = attribute
            self.characterSet = characterSet
            self.originMode = originMode
            self.marginMode = marginMode
            self.characterProtection = characterProtection
        }
    }

    /// What each screen, the normal one and the alternate one, keeps of its own.
    public struct Screen: Sendable, Equatable {
        /// The top and bottom margins (DECSTBM), 0-based rows.
        public var scrollTop: Int
        public var scrollBottom: Int
        /// The left and right margins (DECSLRM), 0-based columns.
        public var marginLeft: Int
        public var marginRight: Int
        /// The columns with a tab stop, in order.
        public var tabStops: [Int]
        /// What DECSC saved on this screen.
        public var savedCursor: SavedCursor
        /// The kitty keyboard flags in force while this screen is shown.
        public var keyboardFlags: KittyKeyboardFlags
        /// The kitty keyboard flags pushed below them, the oldest first.
        public var keyboardFlagStack: [KittyKeyboardFlags]

        public init(
            scrollTop: Int,
            scrollBottom: Int,
            marginLeft: Int,
            marginRight: Int,
            tabStops: [Int],
            savedCursor: SavedCursor,
            keyboardFlags: KittyKeyboardFlags = [],
            keyboardFlagStack: [KittyKeyboardFlags] = []
        ) {
            self.scrollTop = scrollTop
            self.scrollBottom = scrollBottom
            self.marginLeft = marginLeft
            self.marginRight = marginRight
            self.tabStops = tabStops
            self.savedCursor = savedCursor
            self.keyboardFlags = keyboardFlags
            self.keyboardFlagStack = keyboardFlagStack
        }
    }

    public var characterSets: CharacterSets

    /// Whether the cursor stands in the last column (or on the right
    /// margin) after a character was written there, and the next character
    /// wraps first. The cursor's column is the same either way.
    public var pendingWrap: Bool

    public var normal: Screen
    public var alternate: Screen

    public init(characterSets: CharacterSets, pendingWrap: Bool, normal: Screen, alternate: Screen) {
        self.characterSets = characterSets
        self.pendingWrap = pendingWrap
        self.normal = normal
        self.alternate = alternate
    }
}

extension CharSets {
    /// The final byte that designates a mapping table, the lowest one where
    /// several designate the same table. `nil` for US ASCII, which is kept
    /// as no table.
    static func designator(of table: [UInt8: String]?) -> UInt8? {
        guard let table, !table.isEmpty else {
            return nil
        }
        return all.filter { $0.value == table }.keys.min()
    }

    /// The mapping table a final byte designates, as `ESC (` stores it.
    static func table(designatedBy designator: UInt8?) -> [UInt8: String]? {
        guard let designator, let table = all[designator], !table.isEmpty else {
            return nil
        }
        return table
    }
}

extension Terminal {
    /// Copies the state that is not in the cells, the colors or the modes,
    /// under one terminal lock.
    ///
    /// Do not call this method while you hold ``terminalLock`` or from a
    /// terminal delegate callback that already holds it.
    public func restorableState() -> TerminalRestorableState {
        terminalLock.withLock { restorableStateLocked() }
    }

    /// Sets the state that is not in the cells, the colors or the modes, as
    /// ``restorableState()`` copied it, under one terminal lock. Places and
    /// margins outside the screen are brought inside it.
    ///
    /// Do not call this method while you hold ``terminalLock`` or from a
    /// terminal delegate callback that already holds it.
    public func restore(_ state: TerminalRestorableState) {
        terminalLock.withLock { restoreLocked(state) }
    }

    func restorableStateLocked() -> TerminalRestorableState {
        terminalLock.preconditionLocked()
        return TerminalRestorableState(
            characterSets: TerminalRestorableState.CharacterSets(
                designations: gCharsets.map { CharSets.designator(of: $0) },
                invoked: Int(gLevel),
                active: CharSets.designator(of: charset)),
            pendingWrap: buffer.pendingWrap,
            normal: screenState(normalBuffer, keyboard: keyboardModeNormal),
            alternate: screenState(altBuffer, keyboard: keyboardModeAlt))
    }

    func restoreLocked(_ state: TerminalRestorableState) {
        terminalLock.preconditionLocked()
        let sets = state.characterSets
        gCharsets = (0..<4).map { index in
            CharSets.table(designatedBy: index < sets.designations.count ? sets.designations[index] : nil)
        }
        gLevel = UInt8(min(max(sets.invoked, 0), 3))
        charset = CharSets.table(designatedBy: sets.active)

        restore(state.normal, into: normalBuffer, keyboard: &keyboardModeNormal)
        restore(state.alternate, into: altBuffer, keyboard: &keyboardModeAlt)

        // After the margins, whose setters leave the cursor alone.
        buffer.pendingWrap = state.pendingWrap
    }

    private func screenState(_ buffer: Buffer, keyboard: KeyboardModeState) -> TerminalRestorableState.Screen {
        TerminalRestorableState.Screen(
            scrollTop: buffer.scrollTop,
            scrollBottom: buffer.scrollBottom,
            marginLeft: buffer.marginLeft,
            marginRight: buffer.marginRight,
            tabStops: buffer.tabStops.indices.filter { $0 < buffer.cols && buffer.tabStops[$0] },
            savedCursor: TerminalRestorableState.SavedCursor(
                x: buffer.savedX,
                y: buffer.savedY,
                pendingWrap: buffer.savedPendingWrap,
                attribute: buffer.savedAttr,
                characterSet: CharSets.designator(of: buffer.savedCharset),
                originMode: buffer.savedOriginMode,
                marginMode: buffer.savedMarginMode,
                characterProtection: buffer.savedCharacterProtection),
            keyboardFlags: keyboard.flags,
            keyboardFlagStack: keyboard.stack)
    }

    private func restore(_ screen: TerminalRestorableState.Screen, into buffer: Buffer, keyboard: inout KeyboardModeState) {
        let lastRow = buffer.rows - 1
        let lastColumn = buffer.cols - 1

        buffer.scrollTop = min(max(screen.scrollTop, 0), lastRow)
        buffer.scrollBottom = min(max(screen.scrollBottom, buffer.scrollTop), lastRow)
        buffer.marginLeft = min(max(screen.marginLeft, 0), lastColumn)
        buffer.marginRight = min(max(screen.marginRight, buffer.marginLeft), lastColumn)

        var stops = [Bool](repeating: false, count: buffer.cols)
        for column in screen.tabStops where column >= 0 && column < buffer.cols {
            stops[column] = true
        }
        buffer.tabStops = stops

        let saved = screen.savedCursor
        buffer.savedX = min(max(saved.x, 0), lastColumn)
        buffer.savedY = min(max(saved.y, 0), lastRow)
        buffer.savedPendingWrap = saved.pendingWrap
        buffer.savedAttr = saved.attribute
        buffer.savedCharset = CharSets.table(designatedBy: saved.characterSet)
        buffer.savedOriginMode = saved.originMode
        buffer.savedMarginMode = saved.marginMode
        buffer.savedCharacterProtection = saved.characterProtection

        keyboard.flags = screen.keyboardFlags
        keyboard.stack = Array(screen.keyboardFlagStack.suffix(Terminal.keyboardModeStackLimit))
    }
}

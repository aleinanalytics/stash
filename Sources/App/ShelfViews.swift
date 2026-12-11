import AppKit

/// Root view of a shelf: rounded blurred background, header buttons, body and footer.
/// It is also the drop target for the whole panel.
@MainActor
final class ShelfView: NSView {
    unowned let controller: ShelfController

    private let effect = NSVisualEffectView()
    private let highlight = NSView()
    private let body = NSView()
    private let closeButton = ShelfView.symbolButton("xmark.circle.fill", L("Close Shelf"))
    private let menuButton = ShelfView.symbolButton("ellipsis.circle.fill", L("Actions"))
    private let footer = FooterButton()
    private let empty = EmptyView()
    private lazy var pile = PileView(controller: controller)
    private lazy var list = ListView(controller: controller)
    private weak var current: NSView?

    var menuAnchor: NSView { menuButton }

    init(controller: ShelfController, frame: NSRect) {
        self.controller = controller
        super.init(frame: frame)

        effect.frame = bounds
        effect.autoresizingMask = [.width, .height]
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: 16)
        addSubview(effect)

        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 12
        highlight.isHidden = true

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        menuButton.target = self
        menuButton.action = #selector(menuTapped)

        footer.target = self
        footer.action = #selector(footerTapped)
        footer.onDragOut = { [weak self] event in
            guard let self else { return }
            self.controller.beginDrag(self.controller.shelf.items, event: event, from: self.footer)
        }

        for v in [highlight, body, closeButton, menuButton, footer] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
        }
        NSLayoutConstraint.activate([
            highlight.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 5),
            highlight.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -5),
            highlight.topAnchor.constraint(equalTo: effect.topAnchor, constant: 5),
            highlight.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -5),

            closeButton.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 9),
            closeButton.topAnchor.constraint(equalTo: effect.topAnchor, constant: 8),
            menuButton.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -9),
            menuButton.topAnchor.constraint(equalTo: effect.topAnchor, constant: 8),

            body.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 6),
            body.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -6),
            body.topAnchor.constraint(equalTo: effect.topAnchor, constant: 32),
            body.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -2),

            footer.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -8),
            footer.heightAnchor.constraint(equalToConstant: 20),
            footer.widthAnchor.constraint(lessThanOrEqualTo: effect.widthAnchor, constant: -20),
        ])

        var types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff]
        types += NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        registerForDraggedTypes(types)
    }

    required init?(coder: NSCoder) { fatalError() }

    func reload(_ shelf: Shelf, selection: UUID?) {
        let mode: NSView
        if shelf.items.isEmpty {
            mode = empty
        } else if shelf.expanded {
            list.show(shelf.items, selection: selection)
            mode = list
        } else {
            pile.items = shelf.items
            mode = pile
        }
        if current !== mode {
            current?.removeFromSuperview()
            mode.translatesAutoresizingMaskIntoConstraints = false
            body.addSubview(mode)
            NSLayoutConstraint.activate([
                mode.leadingAnchor.constraint(equalTo: body.leadingAnchor),
                mode.trailingAnchor.constraint(equalTo: body.trailingAnchor),
                mode.topAnchor.constraint(equalTo: body.topAnchor),
                mode.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            ])
            current = mode
        }
        footer.isHidden = shelf.items.isEmpty
        footer.title = itemCountText(shelf.items.count)
        footer.image = NSImage(systemSymbolName: shelf.expanded ? "chevron.up" : "chevron.down",
                               accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        footer.toolTip = L("Drag to take everything, click to switch view")
    }

    @objc private func closeTapped() { controller.close() }
    @objc private func footerTapped() { controller.toggleList() }
    @objc private func menuTapped() {
        let m = controller.actionsMenu()
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: menuButton.bounds.height + 4), in: menuButton)
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        switch (event.keyCode, cmd, event.charactersIgnoringModifiers) {
        case (49, false, _): controller.toggleQuickLook()                         // space
        case (53, false, _): controller.selection = nil                           // escape
        case (51, _, _), (117, _, _):                                             // delete
            if let sel = controller.selection { controller.remove([sel]) }
        case (_, true, "w"): controller.close()
        case (_, true, "c"): controller.copy(controller.shelf.items.filter { controller.selection == nil || $0.id == controller.selection })
        default: super.keyDown(with: event)
        }
    }

    // MARK: Drop target

    private func isOwnDrag(_ info: NSDraggingInfo) -> Bool {
        (info.draggingSource as? ShelfController) === controller
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !isOwnDrag(sender) else { return [] }
        highlight.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        highlight.isHidden = false
        if current === empty { empty.showActions(Prefs.shared.activeInstantActions) }
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !isOwnDrag(sender) else { return [] }
        if current === empty {
            empty.hovered = empty.action(at: empty.convert(sender.draggingLocation, from: nil))
            highlight.isHidden = empty.hovered != nil
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { endDropFeedback() }
    override func draggingEnded(_ sender: NSDraggingInfo) { endDropFeedback() }

    private func endDropFeedback() {
        highlight.isHidden = true
        empty.hovered = nil
        empty.showActions([])
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let action = current === empty ? empty.hovered : nil
        endDropFeedback()
        if let action { return controller.share(sender.draggingPasteboard, with: action) }
        return controller.accept(sender.draggingPasteboard)
    }

    // MARK: Helpers

    static func symbolButton(_ name: String, _ label: String) -> NSButton {
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(cfg) ?? NSImage()
        let b = NSButton(image: img, target: nil, action: nil)
        b.isBordered = false
        b.contentTintColor = .tertiaryLabelColor
        b.toolTip = label
        return b
    }

    static func roundedMask(radius r: CGFloat) -> NSImage {
        let d = r * 2 + 1
        let img = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }
}

/// Shown while the shelf is empty. While something is dragged over it, it can also
/// offer instant actions (AirDrop, Messages, Mail): dropping on one shares right away.
final class EmptyView: NSView {
    private let icon = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: L("Drop files here"))
    private var tiles: [ActionTile] = []
    private let tileHeight: CGFloat = 54

    var hovered: InstantAction? {
        didSet { tiles.forEach { $0.isHighlighted = $0.action == hovered } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let cfg = NSImage.SymbolConfiguration(pointSize: 26, weight: .light)
        icon.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        addSubview(icon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func showActions(_ actions: [InstantAction]) {
        guard actions != tiles.map(\.action) else { return }
        tiles.forEach { $0.removeFromSuperview() }
        tiles = actions.map(ActionTile.init(action:))
        tiles.forEach(addSubview)
        hovered = nil
        needsLayout = true
        needsDisplay = true
    }

    func action(at point: NSPoint) -> InstantAction? {
        tiles.first { $0.frame.contains(point) }?.action
    }

    private var dropRect: NSRect {
        var r = bounds.insetBy(dx: 8, dy: 6)
        if !tiles.isEmpty { r.origin.y += tileHeight + 4; r.size.height -= tileHeight + 4 }
        return r
    }

    override func layout() {
        super.layout()
        let r = dropRect
        let compact = !tiles.isEmpty
        icon.isHidden = compact && r.height < 70
        let iconSize = icon.isHidden ? .zero : icon.fittingSize
        let labelWidth = r.width - 20
        let labelSize = label.sizeThatFits(NSSize(width: labelWidth, height: 100))
        let total = iconSize.height + (icon.isHidden ? 0 : 8) + labelSize.height
        let top = r.midY + total / 2
        icon.frame = NSRect(x: r.midX - iconSize.width / 2, y: top - iconSize.height, width: iconSize.width, height: iconSize.height)
        label.frame = NSRect(x: r.midX - labelWidth / 2, y: top - total, width: labelWidth, height: labelSize.height)

        guard !tiles.isEmpty else { return }
        let width = (bounds.width - 16) / CGFloat(tiles.count)
        for (i, tile) in tiles.enumerated() {
            tile.frame = NSRect(x: 8 + CGFloat(i) * width, y: 4, width: width, height: tileHeight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: dropRect, xRadius: 12, yRadius: 12)
        p.lineWidth = 1.5
        p.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.tertiaryLabelColor.setStroke()
        p.stroke()
    }
}

final class ActionTile: NSView {
    let action: InstantAction
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    var isHighlighted = false {
        didSet {
            layer?.backgroundColor = isHighlighted ? NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor : nil
            label.textColor = isHighlighted ? .labelColor : .secondaryLabelColor
        }
    }

    init(action: InstantAction) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        icon.image = action.image
        icon.imageScaling = .scaleProportionallyUpOrDown
        label.stringValue = action.title
        label.font = .systemFont(ofSize: 9.5, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(icon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: bounds.midX - 14, y: bounds.height - 33, width: 28, height: 28)
        label.frame = NSRect(x: 2, y: 4, width: bounds.width - 4, height: 13)
    }
}

/// The compact view: a small pile of thumbnails. Dragging it takes every item.
final class PileView: NSView {
    unowned let controller: ShelfController
    private var images: [NSImage] = []
    private var dragStarted = false

    var items: [ShelfItem] = [] {
        didSet {
            images = items.prefix(3).map { Thumbs.shared.image(for: $0, size: 128) { [weak self] _ in self?.refresh() } }
            needsDisplay = true
            toolTip = items.count == 1 ? items[0].name : nil
        }
    }

    init(controller: ShelfController) {
        self.controller = controller
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        images = items.prefix(3).map { Thumbs.shared.image(for: $0, size: 128) }
        needsDisplay = true
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        StackRenderer.draw(images, in: bounds.insetBy(dx: 12, dy: 4))
    }

    override func mouseDown(with event: NSEvent) {
        dragStarted = false
        window?.makeFirstResponder(window?.contentView)
        if event.clickCount == 2 {
            if items.count == 1 { controller.open(items[0]) } else { controller.toggleList() }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted else { return }
        dragStarted = true
        controller.beginDrag(items, event: event, from: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? { controller.actionsMenu() }
}

/// The expanded view: one row per item.
final class ListView: NSScrollView {
    unowned let controller: ShelfController
    private let stack = NSStackView()

    init(controller: ShelfController) {
        self.controller = controller
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        documentView = doc
        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: [ShelfItem], selection: UUID?) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in items {
            let row = ItemRow(item: item, controller: controller)
            row.isSelected = item.id == selection
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class ItemRow: NSView {
    let item: ShelfItem
    unowned let controller: ShelfController
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let removeButton = ShelfView.symbolButton("xmark.circle.fill", L("Remove from Shelf"))
    private var hovering = false { didSet { updateBackground() } }
    private var dragStarted = false
    var isSelected = false { didSet { updateBackground() } }

    init(item: ShelfItem, controller: ShelfController) {
        self.item = item
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7

        icon.image = Thumbs.shared.image(for: item, size: 64) { [weak self] img in self?.icon.image = img }
        icon.imageScaling = .scaleProportionallyUpOrDown
        label.stringValue = item.name
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = item.kind == .link ? item.link : item.url?.path
        if !item.isAvailable {
            alphaValue = 0.45   // on a disk that is not connected right now
            label.toolTip = (item.path ?? "") + "\n" + L("The disk with this file is not connected.")
        }

        removeButton.target = self
        removeButton.action = #selector(removeTapped)
        removeButton.contentTintColor = .secondaryLabelColor
        removeButton.isHidden = true

        for v in [icon, label, removeButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 18),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        // After a row is removed the list is rebuilt under a still pointer, which sends no
        // mouseEntered: check by hand so the next row's x is ready for a quick second click.
        if let window {
            hovering = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }

    @objc private func removeTapped() { controller.remove([item.id]) }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    private func updateBackground() {
        let color: NSColor = isSelected ? .controlAccentColor.withAlphaComponent(0.25)
            : hovering ? .labelColor.withAlphaComponent(0.07) : .clear
        layer?.backgroundColor = color.cgColor
        removeButton.isHidden = !(hovering || isSelected)
    }

    override func mouseDown(with event: NSEvent) {
        dragStarted = false
        window?.makeFirstResponder(window?.contentView)
        if event.clickCount == 2 { controller.open(item); return }
        controller.selection = item.id
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted else { return }
        dragStarted = true
        controller.beginDrag([item], event: event, from: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? { controller.itemMenu(for: item) }
}

/// "3 items" under the shelf. Click switches pile and list; dragging takes everything.
final class FooterButton: NSButton {
    var onDragOut: ((NSEvent) -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        font = .systemFont(ofSize: 11, weight: .medium)
        contentTintColor = .secondaryLabelColor
        imagePosition = .imageTrailing
        imageHugsTitle = true
        lineBreakMode = .byTruncatingTail
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                if bounds.contains(convert(next.locationInWindow, from: nil)) { sendAction(action, to: target) }
                return
            }
            let p = next.locationInWindow
            if hypot(p.x - start.x, p.y - start.y) > 4 {
                onDragOut?(next)
                return
            }
        }
    }
}

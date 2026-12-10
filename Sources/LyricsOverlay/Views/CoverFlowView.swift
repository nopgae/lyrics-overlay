import SwiftUI

/// Classic Cover Flow of the tracks played this session, then YouTube Music's queue: covers tilt away on both sides
/// of the selected one. Flip with the arrow keys, the scroll wheel or trackpad, a drag,
/// or a click on a side cover.
///
/// Clicking the centre cover (or Return) opens its lyrics; flipping alone leaves them be.
/// Double-clicking a cover plays it (YouTube Music only, from its queue).
/// Horizontal (the full-window mode) adds reflections and a caption; vertical (the cover
/// column beside the lyrics) puts older tracks above.
struct CoverFlowView: View {
    @Environment(LyricsModel.self) private var model
    var vertical = false
    /// Called when the centre cover is clicked or Return is pressed.
    var onOpen: (RecentTrack) -> Void = { _ in }

    @State private var selected = 0
    @State private var dragOffset: Double = 0
    @State private var scrollAccum: CGFloat = 0
    @State private var monitor: Any?
    /// In window coordinates (top-left origin), so scrolls elsewhere in the window are left alone.
    @State private var frame: CGRect = .zero
    @FocusState private var focused: Bool
    /// Snaps back to the playing (or opened) track after a few idle seconds.
    @State private var idleReturn: Task<Void, Never>?

    var body: some View {
        let tracks = model.flowTracks
        GeometryReader { geo in
            // Horizontal: cover, its reflection (0.3·side) and a ~80 pt caption fill the height.
            let side = vertical ? min(geo.size.width, geo.size.height * 0.72)
                                : max(40, min((geo.size.height - 80) / 1.3, geo.size.width * 0.3))
            VStack(spacing: 0) {
                ZStack {
                    // Only covers near the selection: a 100-song queue would otherwise be 100 3D layers.
                    ForEach(Array(tracks.enumerated()).filter { abs($0.offset - selected) <= Self.drawnRadius },
                            id: \.element.id) { i, track in
                        let d = Double(i - selected) + dragOffset
                        let tilt = max(-1, min(1, d)) * 55
                        Cover(track: track, side: side, reflection: !vertical)
                            .rotation3DEffect(.degrees(vertical ? tilt : -tilt),
                                              axis: vertical ? (1, 0, 0) : (0, 1, 0), perspective: 0.35)
                            .scaleEffect(1 - min(abs(d), 1) * 0.22)
                            .offset(x: vertical ? 0 : Self.spread(d, side: side),
                                    y: vertical ? Self.spread(d, side: side) : 0)
                            .zIndex(-abs(d))
                            // Declared first so a double click isn't also taken as a single one.
                            .onTapGesture(count: 2) { model.play(track) }
                            .onTapGesture {
                                if i != selected { select(i) } else { onOpen(track) }
                            }
                    }
                }
                .frame(width: geo.size.width, height: vertical ? geo.size.height : side)
                // With nothing on one side (the usual case: no newer track below), push the
                // centre cover to that edge so it sits next to the title instead of leaving a gap.
                .offset(y: vertical ? Self.edgeShift(selected: selected, count: tracks.count,
                                                    room: (geo.size.height - side) / 2) : 0)
                if !vertical {
                    Color.clear.frame(height: side * 0.3)  // the reflections hang into this
                    caption(tracks)
                    Spacer(minLength: 0)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture()
                .onChanged { dragOffset = (vertical ? $0.translation.height : $0.translation.width) / (side * 0.45) }
                .onEnded { _ in
                    let target = selected - Int(dragOffset.rounded())
                    dragOffset = 0
                    select(target)
                })
        }
        .mask {
            if vertical {
                // Fade only the ends that have covers stacked into them; widened so shadows aren't cut.
                let above = selected > 0, below = selected < tracks.count - 1
                LinearGradient(stops: [.init(color: above ? .clear : .black, location: 0), .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.88), .init(color: below ? .clear : .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .padding(.horizontal, -60)
                    .padding(.bottom, below ? 0 : -60)
            } else {
                Color.black
            }
        }
        .overlay(alignment: .top) {
            if vertical, selected != model.flowCurrentIndex { nowPlayingButton }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .animation(.spring(duration: 0.45), value: selected)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        // Follow track changes and "Back to Now Playing"; a browsed track stays selected.
        .onChange(of: tracks.map(\.id), initial: true) { syncSelection() }
        .onChange(of: model.browsedTrack?.id) { syncSelection() }
        .onKeyPress(vertical ? .upArrow : .leftArrow) { select(selected - 1); return .handled }
        .onKeyPress(vertical ? .downArrow : .rightArrow) { select(selected + 1); return .handled }
        .onKeyPress(.return) {
            guard tracks.indices.contains(selected) else { return .ignored }
            onOpen(tracks[selected])
            return .handled
        }
        .onAppear {
            focused = true
            guard monitor == nil else { return }  // onAppear can repeat without onDisappear
            // SwiftUI on macOS has no scroll-wheel gesture; flip one cover per ~40 pt scrolled.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                guard e.window?.frameAutosaveName == FullLyricsWindowController.autosaveName,
                      let height = e.window?.contentView?.bounds.height,
                      frame.contains(CGPoint(x: e.locationInWindow.x, y: height - e.locationInWindow.y))
                else { return e }
                let delta = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? -e.scrollingDeltaX : -e.scrollingDeltaY
                scrollAccum += e.hasPreciseScrollingDeltas ? delta : delta * 20
                if abs(scrollAccum) >= 40 {
                    select(selected + (scrollAccum > 0 ? 1 : -1))
                    scrollAccum = 0
                }
                return nil
            }
        }
        .onDisappear {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            idleReturn?.cancel()
        }
    }

    private func select(_ i: Int) {
        let tracks = model.flowTracks
        guard !tracks.isEmpty else { return }
        selected = max(0, min(tracks.count - 1, i))
        idleReturn?.cancel()
        idleReturn = Task {
            try? await Task.sleep(for: .seconds(Self.idleSeconds))
            if !Task.isCancelled, dragOffset == 0 { syncSelection() }
        }
    }

    static let idleSeconds = 6.0
    /// Covers this far from the selection are drawn; beyond it they're off screen or hidden behind.
    static let drawnRadius = 15

    private func backToNowPlaying() {
        idleReturn?.cancel()
        model.browse(nil)
        syncSelection()
    }

    private func syncSelection() {
        let tracks = model.flowTracks
        selected = model.browsedTrack.flatMap { b in tracks.firstIndex { $0.id == b.id } } ?? max(0, model.flowCurrentIndex)
    }

    static func edgeShift(selected: Int, count: Int, room: CGFloat) -> CGFloat {
        let above = selected > 0, below = selected < count - 1
        return above == below ? 0 : above ? room : -room
    }

    /// The neighbours sit just beside the centre cover; the rest stack up tightly.
    static func spread(_ d: Double, side: CGFloat) -> CGFloat {
        let near = side * 0.78, step = side * 0.2
        let a = abs(d)
        let mag = a <= 1 ? a * near : near + (a - 1) * step
        return d < 0 ? -mag : mag
    }

    /// `playing` false: the centre cover is the last track played (e.g. restored after a relaunch).
    static func position(_ offset: Int, playing: Bool = true) -> String {
        switch offset {
        case 0: playing ? "Now Playing" : "Last Played"
        case 1: "Up Next"
        case let n where n > 1: "In \(n) songs"
        default: "\(-offset) ago"
        }
    }

    @ViewBuilder
    private func caption(_ tracks: [RecentTrack]) -> some View {
        if tracks.indices.contains(selected) {
            let t = tracks[selected]
            VStack(spacing: 4) {
                Text(t.title).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Text(t.artist).font(.system(size: 15)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                Text(Self.position(selected - model.flowCurrentIndex, playing: model.snapshot != nil))
                    .font(.caption).foregroundStyle(.white.opacity(0.45))
                nowPlayingButton  // always laid out, so the caption keeps its height
                    .opacity(selected == model.flowCurrentIndex ? 0 : 1)
                    .allowsHitTesting(selected != model.flowCurrentIndex)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 40)
        } else {
            Text("Songs you play show up here").font(.title3).foregroundStyle(.white.opacity(0.6))
        }
    }
}

extension CoverFlowView {
    var nowPlayingButton: some View {
        Button { backToNowPlaying() } label: {
            Label("Now Playing", systemImage: "arrow.uturn.backward").font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .padding(.top, 6)
    }
}

private struct Cover: View {
    let track: RecentTrack
    let side: CGFloat
    let reflection: Bool

    var body: some View {
        if reflection {
            // As an overlay the reflection tilts with the cover but takes no layout space.
            art.overlay(alignment: .bottom) {
                art.scaleEffect(y: -1)
                    .mask(LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.3)],
                                         startPoint: .top, endPoint: .bottom))
                    .offset(y: side + 2)
            }
        } else {
            art.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        }
    }

    private var art: some View {
        Group {
            if let image = track.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(Color(white: 0.18))
                    Image(systemName: "music.note").font(.system(size: side * 0.25)).foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(width: side, height: side)
        .clipped()
    }
}

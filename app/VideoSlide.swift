// Deploy Center — the sliders of the video editor. A drag is kept when it is let go; the arrow keys and VoiceOver
// change the value without ever holding it, so such a change is kept at once.

struct Sliding {
    /// Where a held slider is; nil when it is not being dragged.
    private(set) var value: Double?
    private var held = false

    /// A new value of the slider; returns it when it is to be kept now.
    mutating func set(_ v: Double) -> Double? {
        if held { value = v; return nil }
        return v
    }
    /// The slider was taken or let go; returns what is to be kept.
    mutating func hold(_ on: Bool) -> Double? {
        held = on
        defer { value = nil }
        return on ? nil : value
    }
}

extension VideoProject {
    /// The music volume as the slider says it. A drag (`held`) becomes a step when it ends, anything else is one.
    func slideMusic(_ v: Double, held: Bool) {
        if held { musicVolume = v } else if v != musicVolume { edit { musicVolume = v } }
    }
}

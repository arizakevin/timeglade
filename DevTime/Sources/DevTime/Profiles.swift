import Foundation

/// Which profile was active at any moment, from the profile_log table ("" = no profile).
struct ProfileTimeline {
    private var entries: [(ts: Int64, name: String)] = []

    init(db: Database) {
        entries = db.query("SELECT ts, profile FROM profile_log ORDER BY ts", [], { ($0.int(0), $0.text(1)) })
    }

    func at(_ t: Double) -> String {
        var lo = 0, hi = entries.count
        let key = Int64(t)
        while lo < hi { let m = (lo + hi) / 2; if entries[m].ts <= key { lo = m + 1 } else { hi = m } }
        return lo > 0 ? entries[lo - 1].name : ""
    }

    var current: String { entries.last?.name ?? "" }

    /// The stretches inside [from, to) during which one profile was active.
    func segments(from: Double, to: Double) -> [(start: Double, end: Double, profile: String)] {
        var out: [(Double, Double, String)] = []
        var cursor = from
        var name = at(from)
        for e in entries where Double(e.ts) > from && Double(e.ts) < to {
            out.append((cursor, Double(e.ts), name))
            cursor = Double(e.ts)
            name = e.name
        }
        out.append((cursor, to, name))
        return out
    }
}

extension Database {
    func setActiveProfile(_ name: String, at ts: Int64 = Int64(Date().timeIntervalSince1970)) {
        exec("INSERT OR REPLACE INTO profile_log (ts, profile) VALUES (?, ?)", [.int(ts), .text(name)])
    }
}

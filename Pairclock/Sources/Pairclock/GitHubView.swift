import SwiftUI

/// GitHub activity: totals, contribution heatmap, top repositories, merged and opened pull requests, recent commits.
struct GitHubView: View {
    @ObservedObject var store: Store
    var compact = true

    var body: some View {
        switch store.github {
        case .idle:
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        case .loading(let previous):
            if let s = previous { content(s, loading: true) } else {
                VStack(spacing: 8) { ProgressView(); Text("Reading your GitHub activity…").font(.system(size: 11)).foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        case .ready(let s):
            content(s, loading: false)
        case .notConnected(let msg):
            message(symbol: "person.crop.circle.badge.exclamationmark", title: "Connect GitHub", text: msg, button: "Check again")
        case .failed(let msg):
            message(symbol: "exclamationmark.triangle", title: "Couldn't read GitHub", text: msg, button: "Try again")
        }
    }

    private func message(symbol: String, title: String, text: String, button: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
            Text("Pairclock uses the GitHub CLI you're signed in with. It never sees or stores your token.")
                .font(.system(size: 10)).foregroundStyle(.tertiary).multilineTextAlignment(.center)
            Button(button) { store.loadGitHub(force: true) }.controlSize(.small)
        }
        .padding(.top, 30).frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func content(_ s: GHSnapshot, loading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("@\(s.login)").font(.system(size: 13, weight: .semibold))
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { store.loadGitHub(force: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                    .help("Refresh (updated \(Fmt.ago(s.fetchedAt)))")
            }
            stats(s)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(s.yearTotal) contributions in the last year").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Heatmap(weeks: s.weeks)
            }
            if !s.repos.isEmpty { repos(s) }
            pulls(title: "Merged pull requests", prs: s.merged, total: s.mergedCount, limit: compact ? 5 : 15)
            if !compact {
                pulls(title: "Opened pull requests", prs: s.opened, total: s.opened.count, limit: 15)
                commits(s)
            }
            if s.privateContributions > 0 {
                Text("Includes \(s.privateContributions) contributions to private repositories you chose to count.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
    }

    private func stats(_ s: GHSnapshot) -> some View {
        HStack(spacing: 8) {
            stat("Commits", s.commits, Theme.active)
            stat("PRs opened", s.pullRequests, Color(red: 0.36, green: 0.62, blue: 0.98))
            stat("Merged", s.mergedCount, Theme.background)
            stat("Reviews", s.reviews, Color(red: 0.98, green: 0.60, blue: 0.30))
        }
    }

    private func stat(_ title: String, _ value: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: compact ? 20 : 26, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(title).font(.system(size: 10)).foregroundStyle(color)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }

    private func repos(_ s: GHSnapshot) -> some View {
        let top = Array(s.repos.prefix(compact ? 5 : 10))
        let scale = Double(top.first?.commits ?? 1)
        return VStack(alignment: .leading, spacing: 9) {
            Text("Top repositories").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(top) { r in
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        RepoIcon(repo: r.name)
                        Text(r.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        if r.isPrivate { Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary) }
                        Spacer(minLength: 4)
                        Text("\(r.commits) commits").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    SplitBar(active: Double(r.commits), background: 0, scale: scale)
                }
            }
        }
    }

    private func pulls(title: String, prs: [GHPR], total: Int, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(total)").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            if prs.isEmpty { Text("None in this period").font(.system(size: 11)).foregroundStyle(.tertiary) }
            ForEach(prs.prefix(limit)) { pr in
                Button { if let u = URL(string: pr.url) { NSWorkspace.shared.open(u) } } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: pr.state == "MERGED" ? "arrow.triangle.merge" : pr.state == "CLOSED" ? "xmark.circle" : "arrow.triangle.pull")
                            .font(.system(size: 11))
                            .foregroundStyle(pr.state == "MERGED" ? Theme.background : pr.state == "CLOSED" ? Color.red : Theme.active)
                            .frame(width: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pr.title).font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail)
                            Text("\(pr.repo) #\(pr.number) · \(Fmt.ago(pr.date))").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Open on GitHub")
            }
        }
    }

    private func commits(_ s: GHSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Recent commits").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            if s.recentCommits.isEmpty { Text("None in this period").font(.system(size: 11)).foregroundStyle(.tertiary) }
            ForEach(s.recentCommits.prefix(25)) { c in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "smallcircle.filled.circle").font(.system(size: 8)).foregroundStyle(Theme.active).padding(.top, 3).frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.message).font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail)
                        Text("\(c.repo) · \(Fmt.ago(c.date))").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Uses the local project icon when the repository has the same name as a project folder.
struct RepoIcon: View {
    let repo: String
    var body: some View {
        let name = repo.components(separatedBy: "/").last ?? repo
        if let project = IconStore.shared.localProject(matching: name) {
            ProjectIconView(name: project, size: 18)
        } else {
            SiteIconView(label: "github.com", size: 18)
        }
    }
}

struct Heatmap: View {
    let weeks: [[GHDay]]
    @State private var hovered: GHDay?

    private var maxCount: Int { max(weeks.flatMap { $0 }.map(\.count).max() ?? 1, 1) }

    private func color(_ n: Int) -> Color {
        if n == 0 { return Color.primary.opacity(0.08) }
        let f = Double(n) / Double(maxCount)
        return Theme.active.opacity(f < 0.25 ? 0.35 : f < 0.5 ? 0.55 : f < 0.75 ? 0.8 : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                let cols = max(weeks.count, 1)
                let gap: CGFloat = 2
                let cell = (g.size.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
                Canvas { ctx, _ in
                    for (i, week) in weeks.enumerated() {
                        for d in week {
                            let r = CGRect(x: CGFloat(i) * (cell + gap), y: CGFloat(d.weekday) * (cell + gap), width: cell, height: cell)
                            ctx.fill(Path(roundedRect: r, cornerRadius: cell * 0.2), with: .color(color(d.count)))
                        }
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        let col = Int(p.x / (cell + gap)), row = Int(p.y / (cell + gap))
                        hovered = weeks.indices.contains(col) ? weeks[col].first { $0.weekday == row } : nil
                    case .ended: hovered = nil
                    }
                }
            }
            .aspectRatio(CGFloat(max(weeks.count, 1)) / 7.4, contentMode: .fit)
            Text(hovered.map { "\($0.count) contribution\($0.count == 1 ? "" : "s") on \($0.date)" } ?? "Hover a square for the day")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

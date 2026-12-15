import Foundation

struct GHDay: Hashable { var date: String; var count: Int; var weekday: Int }
struct GHRepo: Identifiable { var id: String { name }; var name: String; var isPrivate: Bool; var commits: Int }
struct GHPR: Identifiable {
    var id: String { "\(repo)#\(number)" }
    var title: String; var number: Int; var repo: String; var url: String
    var state: String      // MERGED / OPEN / CLOSED
    var date: Date
}
struct GHCommit: Identifiable { var id: String; var repo: String; var message: String; var date: Date }

struct GHSnapshot {
    var login: String
    var period: Period
    var mode: PeriodMode = .calendar
    var from: Date
    var fetchedAt = Date()
    var commits = 0, pullRequests = 0, reviews = 0, issues = 0, privateContributions = 0
    var mergedCount = 0
    var weeks: [[GHDay]] = []
    var yearTotal = 0
    var repos: [GHRepo] = []
    var merged: [GHPR] = []
    var opened: [GHPR] = []
    var recentCommits: [GHCommit] = []
}

enum GitHubState {
    case idle
    case loading(GHSnapshot?)           // keeps showing the previous data while refreshing
    case ready(GHSnapshot)
    case notConnected(String)
    case failed(String)
}

/// Reads your GitHub activity through the GitHub CLI (`gh`) you are already signed in with. Timeglade never sees or
/// stores a token; `gh` talks to api.github.com on your behalf.
enum GitHubClient {
    static var ghPath: String? {
        ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    enum Failure: Error { case missing, notSignedIn, other(String) }

    private static func gh(_ args: [String]) throws -> Data {
        guard let path = ghPath else { throw Failure.missing }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["GH_PROMPT_DISABLED"] = "1"
        env["NO_COLOR"] = "1"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(decoding: errData, as: UTF8.self)
            if msg.contains("gh auth login") || msg.contains("not logged") || msg.contains("authentication") { throw Failure.notSignedIn }
            throw Failure.other(String(msg.prefix(200)))
        }
        return data
    }

    /// The contribution graph: the last 52 weeks, whatever the period.
    static func graphStart(now: Date) -> Date {
        let cal = PeriodRange.calendar
        return cal.date(byAdding: .day, value: -364, to: cal.startOfDay(for: now))!
    }

    /// Where the period's counts start: the same dates as every other tab. "All" uses the graph's year,
    /// since GitHub counts contributions over at most one year per query.
    static func range(for period: Period, mode: PeriodMode, now: Date = Date()) -> Date {
        PeriodRange.interval(period, mode: mode, now: now)?.start ?? graphStart(now: now)
    }

    /// Blocking: run off the main thread.
    static func fetch(period: Period, mode: PeriodMode) throws -> GHSnapshot {
        let now = Date()
        let iso = ISO8601DateFormatter()
        let from = range(for: period, mode: mode, now: now)
        let yearFrom = graphStart(now: now)
        let fromDay = iso.string(from: from)   // local midnight as a UTC timestamp, so the search starts on the same day

        let query = """
        query($yfrom: DateTime!, $pfrom: DateTime!, $to: DateTime!, $qm: String!, $qo: String!) {
          viewer { login id
            year: contributionsCollection(from: $yfrom, to: $to) {
              contributionCalendar { totalContributions weeks { contributionDays { date contributionCount weekday } } }
            }
            period: contributionsCollection(from: $pfrom, to: $to) {
              totalCommitContributions totalPullRequestContributions totalPullRequestReviewContributions
              totalIssueContributions restrictedContributionsCount
              commitContributionsByRepository(maxRepositories: 12) { repository { nameWithOwner isPrivate } contributions { totalCount } }
            }
          }
          merged: search(query: $qm, type: ISSUE, first: 40) {
            issueCount nodes { ... on PullRequest { title number url mergedAt repository { nameWithOwner } } }
          }
          opened: search(query: $qo, type: ISSUE, first: 40) {
            issueCount nodes { ... on PullRequest { title number url state merged createdAt repository { nameWithOwner } } }
          }
        }
        """
        let data = try gh(["api", "graphql", "-f", "query=\(query)",
                           "-f", "yfrom=\(iso.string(from: yearFrom))", "-f", "pfrom=\(iso.string(from: from))", "-f", "to=\(iso.string(from: now))",
                           "-f", "qm=author:@me is:pr is:merged merged:>=\(fromDay)", "-f", "qo=author:@me is:pr created:>=\(fromDay)"])
        guard let root = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Failure.other("Unexpected reply") }
        if let errs = root["errors"] as? [[String: Any]], let m = errs.first?["message"] as? String { throw Failure.other(m) }
        guard let d = root["data"] as? [String: Any], let viewer = d["viewer"] as? [String: Any] else { throw Failure.other("No data") }

        var snap = GHSnapshot(login: (viewer["login"] as? String) ?? "", period: period, mode: mode, from: from)
        let userID = (viewer["id"] as? String) ?? ""
        let year = viewer["year"] as? [String: Any]
        let cal = year?["contributionCalendar"] as? [String: Any]
        snap.yearTotal = (cal?["totalContributions"] as? Int) ?? 0
        for w in (cal?["weeks"] as? [[String: Any]]) ?? [] {
            let days = ((w["contributionDays"] as? [[String: Any]]) ?? []).map {
                GHDay(date: ($0["date"] as? String) ?? "", count: ($0["contributionCount"] as? Int) ?? 0, weekday: ($0["weekday"] as? Int) ?? 0)
            }
            snap.weeks.append(days)
        }
        let per = viewer["period"] as? [String: Any]
        snap.commits = (per?["totalCommitContributions"] as? Int) ?? 0
        snap.pullRequests = (per?["totalPullRequestContributions"] as? Int) ?? 0
        snap.reviews = (per?["totalPullRequestReviewContributions"] as? Int) ?? 0
        snap.issues = (per?["totalIssueContributions"] as? Int) ?? 0
        snap.privateContributions = (per?["restrictedContributionsCount"] as? Int) ?? 0
        for r in (per?["commitContributionsByRepository"] as? [[String: Any]]) ?? [] {
            guard let repo = r["repository"] as? [String: Any], let name = repo["nameWithOwner"] as? String else { continue }
            snap.repos.append(GHRepo(name: name, isPrivate: (repo["isPrivate"] as? Bool) ?? false,
                                     commits: ((r["contributions"] as? [String: Any])?["totalCount"] as? Int) ?? 0))
        }
        snap.repos.sort { $0.commits > $1.commits }

        func date(_ s: Any?) -> Date { (s as? String).flatMap { iso.date(from: $0) } ?? .distantPast }
        let mergedSearch = d["merged"] as? [String: Any]
        snap.mergedCount = (mergedSearch?["issueCount"] as? Int) ?? 0
        for n in (mergedSearch?["nodes"] as? [[String: Any]]) ?? [] {
            guard let title = n["title"] as? String else { continue }
            snap.merged.append(GHPR(title: title, number: (n["number"] as? Int) ?? 0,
                                    repo: ((n["repository"] as? [String: Any])?["nameWithOwner"] as? String) ?? "",
                                    url: (n["url"] as? String) ?? "", state: "MERGED", date: date(n["mergedAt"])))
        }
        snap.merged.sort { $0.date > $1.date }
        for n in ((d["opened"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? [] {
            guard let title = n["title"] as? String else { continue }
            let merged = (n["merged"] as? Bool) ?? false
            snap.opened.append(GHPR(title: title, number: (n["number"] as? Int) ?? 0,
                                    repo: ((n["repository"] as? [String: Any])?["nameWithOwner"] as? String) ?? "",
                                    url: (n["url"] as? String) ?? "", state: merged ? "MERGED" : ((n["state"] as? String) ?? "OPEN"),
                                    date: date(n["createdAt"])))
        }
        snap.opened.sort { $0.date > $1.date }

        // Recent commits on the default branch of your top repositories (GitHub's events feed no longer lists commits).
        let top = snap.repos.prefix(6).compactMap { r -> (String, String, String)? in
            let parts = r.name.components(separatedBy: "/")
            return parts.count == 2 ? ("r\(snap.repos.firstIndex { $0.name == r.name } ?? 0)", parts[0], parts[1]) : nil
        }
        if !userID.isEmpty, !top.isEmpty {
            let fields = top.map { alias, owner, name in
                """
                \(alias): repository(owner: "\(owner)", name: "\(name)") { nameWithOwner defaultBranchRef { target { ... on Commit {
                  history(author: {id: $uid}, since: $since, first: 10) { nodes { messageHeadline committedDate oid } } } } } }
                """
            }.joined(separator: "\n")
            let q = "query($uid: ID!, $since: GitTimestamp!) {\n\(fields)\n}"
            if let cdata = try? gh(["api", "graphql", "-f", "query=\(q)", "-f", "uid=\(userID)", "-f", "since=\(iso.string(from: from))"]),
               let croot = (try? JSONSerialization.jsonObject(with: cdata)) as? [String: Any], let cd = croot["data"] as? [String: Any] {
                for (_, v) in cd {
                    guard let repo = v as? [String: Any], let name = repo["nameWithOwner"] as? String,
                          let history = ((repo["defaultBranchRef"] as? [String: Any])?["target"] as? [String: Any])?["history"] as? [String: Any],
                          let nodes = history["nodes"] as? [[String: Any]] else { continue }
                    for n in nodes {
                        snap.recentCommits.append(GHCommit(id: (n["oid"] as? String) ?? UUID().uuidString, repo: name,
                                                           message: (n["messageHeadline"] as? String) ?? "", date: date(n["committedDate"])))
                    }
                }
                snap.recentCommits.sort { $0.date > $1.date }
            }
        }
        return snap
    }
}

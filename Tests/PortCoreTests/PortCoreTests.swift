import Darwin
import Foundation
import Testing
@testable import PortCore

private func proc(_ exe: String, _ args: [String], pid: pid_t = 100, ppid: pid_t = 1, cwd: String? = nil) -> Proc {
    Proc(pid: pid, ppid: ppid, exe: exe, args: args, cwd: cwd)
}

struct DetectTests {
    @Test func stacks() {
        let cases: [(Proc, String, Bool)] = [
            (proc("/opt/homebrew/Cellar/php@8.4/8.4.25/bin/php", ["/opt/homebrew/Cellar/php@8.4/8.4.25/bin/php", "-S", "127.0.0.1:8070",
              "/x/vendor/laravel/framework/src/Illuminate/Foundation/Console/../resources/server.php"]), "Laravel", true),
            (proc("/opt/homebrew/bin/php", ["php", "artisan", "reverb:start", "--port=8160"]), "Reverb", true),
            (proc("/usr/local/bin/node", ["node", "/r/node_modules/.bin/../vite/bin/vite.js", "--", "--port=5243"]), "Vite", true),
            (proc("/usr/local/bin/node", ["next-server (v16.2.12)"]), "Next.js", true),
            (proc("/h/.hermes/node/bin/node", ["/h/.hermes/node/bin/node", "/r/node_modules/astro/bin/astro.mjs", "dev"]), "Astro", true),
            (proc("/usr/local/bin/node", ["node", "./node_modules/.bin/../playwright/cli.js", "run-server"]), "Playwright", true),
            (proc("/Applications/Postgres.app/Contents/Versions/18/bin/postgres", ["postgres", "-D", "/x"]), "Postgres", true),
            (proc("/opt/homebrew/opt/redis/bin/redis-server", ["redis-server 127.0.0.1:6379"]), "Redis", true),
            (proc("/usr/bin/python3", ["python3", "manage.py", "runserver"]), "Django", true),
            (proc("/opt/homebrew/bin/bun", ["bun", "--watch", "server.ts"]), "Bun", false),
            (proc("/tmp/web-backend-8097", ["/tmp/web-backend-8097"]), "web-backend-8…", false),
            (proc("", ["php-fpm: master process (/opt/homebrew/etc/php/8.5/php-fpm.conf)"]), "PHP-FPM", true),
            (proc("/Users/x/.local/share/claude/versions/2.1.347", ["claude"]), "Claude Code", true),
            (proc("/Users/x/.t3/runtime/versions/0.1.3/t3", ["/Users/x/.t3/runtime/versions/0.1.3/t3", "serve"]), "T3 Code", true),
            (proc("/Users/x/.local/share/acme/versions/1.2.3", ["acme"]), "acme", false),
            (proc("/usr/local/bin/node", ["node", "/private/tmp/claude-501/s/1/scratchpad/mock-api.mjs"]), "Node", false),
        ]
        for (p, label, known) in cases {
            let s = Detect.stack(p)
            #expect(s.label == label, Comment(rawValue: p.command))
            #expect(s.known == known, Comment(rawValue: p.command))
        }
    }

    @Test func agentsAreNeverBulkStopped() {
        let claude = proc("/Users/x/.local/share/claude/versions/2.1.347", ["claude"], cwd: "/Users/x")
        let l = Inventory.build([Socket(pid: 100, port: 51194, address: "127.0.0.1")], procs: [100: claude], containers: [:], home: "/Users/x")[0]
        #expect(Activity.isAgent(l))
        #expect(!(Activity.stoppable(l)))
        #expect(!(l.isSystem))
    }

    @Test func systemFilter() {
        let home = "/Users/me"
        #expect(Detect.isSystem(proc("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", []), known: false, home: home))
        #expect(Detect.isSystem(proc("/Users/me/Library/Application Support/x/java", []), known: false, home: home))
        #expect(Detect.isSystem(proc("/usr/libexec/rapportd", []), known: false, home: home))
        #expect(!(Detect.isSystem(proc("/Applications/Postgres.app/Contents/Versions/18/bin/postgres", []), known: true, home: home)))
        #expect(!(Detect.isSystem(proc("/opt/homebrew/bin/bun", []), known: false, home: home)))
    }

    @Test func projectNames() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("portbar-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fm = FileManager.default
        func dir(_ p: String) throws { try fm.createDirectory(atPath: root + p, withIntermediateDirectories: true) }
        try dir("/platform/dev/.git")
        try dir("/platform/dev/.claude/worktrees/fix-x/public")
        try "gitdir: \(root)/platform/dev/.git/worktrees/fix-x\n".write(toFile: root + "/platform/dev/.claude/worktrees/fix-x/.git", atomically: true, encoding: .utf8)
        try dir("/apps/site/.git")
        try dir("/apps/site/src")
        try dir("/loose/thing")
        try dir("/loose/site/public")

        #expect(Detect.project(cwd: root + "/platform/dev", home: root) == "platform · dev")
        #expect(Detect.project(cwd: root + "/platform/dev/.claude/worktrees/fix-x/public", home: root) == "platform · fix-x")
        #expect(Detect.project(cwd: root + "/apps/site/src", home: root) == "site")
        #expect(Detect.project(cwd: root + "/loose/thing", home: root) == "thing")
        #expect(Detect.project(cwd: root + "/loose/site/public", home: root) == "site")
        #expect(Detect.project(cwd: root + "/Library/Application Support/Postgres/var-18", home: root) == nil)
        #expect(Detect.project(cwd: root, home: root) == "~")
        #expect(Detect.project(cwd: "/", home: root) == nil)
    }
}

struct DockerTests {
    @Test func parse() {
        let out = "abc\tapi-db-1\tpostgres:16\t0.0.0.0:5433->5432/tcp, [::]:5433->5432/tcp\tapi\n"
            + "def\tweb\tnginx\t0.0.0.0:8000-8002->80-82/tcp, 0.0.0.0:53->53/udp\t\n"
            + "ghi\tworker\talpine\t\t\n"
        let map = Docker.parse(out)
        #expect(map[5433]?.name == "api-db-1")
        #expect(map[5433]?.project == "api")
        #expect(map[8001]?.id == "def")
        #expect(map[8001]?.project == nil)
        #expect(map[53] == nil)
        #expect(map.count == 4)
    }
}

struct InventoryTests {
    @Test func groupsWorkersUnderMaster() {
        let master = proc("/opt/homebrew/bin/php", ["php", "-S", "127.0.0.1:8124", "/v/Illuminate/Foundation/resources/server.php"], pid: 10, ppid: 5)
        let worker = proc("/opt/homebrew/bin/php", master.args, pid: 11, ppid: 10)
        let sockets = [Socket(pid: 11, port: 8124, address: "127.0.0.1"), Socket(pid: 10, port: 8124, address: "127.0.0.1")]
        let l = Inventory.build(sockets, procs: [10: master, 11: worker], containers: [:])
        #expect(l.count == 1)
        #expect(l[0].main.pid == 10)
        #expect(l[0].stack == "Laravel")
        #expect(l[0].bind == "local")
    }

    @Test func dockerPortsUseContainer() {
        let backend = proc("/Applications/Docker.app/Contents/MacOS/com.docker.backend", ["com.docker.backend", "services"], pid: 20)
        let c = Container(id: "abc", name: "db", image: "postgres", project: "api")
        let sockets = [Socket(pid: 20, port: 5433, address: "::"), Socket(pid: 20, port: 7777, address: "127.0.0.1")]
        let l = Inventory.build(sockets, procs: [20: backend], containers: [5433: c])
        #expect(l[0].stack == "Docker")
        #expect(l[0].project == "api · db")
        #expect(!(l[0].isSystem))
        #expect(l[0].bind == "*")
        #expect(l[1].isSystem)
    }

    @Test func scanFindsOwnSocket() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        #expect(withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) } } == 0)
        #expect(listen(fd, 1) == 0)
        withUnsafeMutablePointer(to: &addr) { _ = $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let port = UInt16(bigEndian: addr.sin_port)
        let hit = Inventory.scan().first { $0.port == port }
        #expect(hit?.main.pid == getpid())
        #expect(hit?.addresses == ["127.0.0.1"])
    }

    @Test func uptimeFormat() {
        let now = Date()
        #expect(uptime(since: now.addingTimeInterval(-42), now: now) == "42s")
        #expect(uptime(since: now.addingTimeInterval(-7200), now: now) == "2h")
        #expect(uptime(since: now.addingTimeInterval(-200_000), now: now) == "2d")
    }
}

struct ActivityTests {
    private func listener(_ port: UInt16, stack: String = "Vite", pid: pid_t = 50) -> Listener {
        Listener(port: port, addresses: ["127.0.0.1"], procs: [proc("/usr/local/bin/node", ["node"], pid: pid)],
                 stack: stack, project: nil, isSystem: false, container: nil)
    }

    @Test func idleClock() {
        let store = UserDefaults(suiteName: "portbar-test-\(UUID().uuidString)")!
        let a = Activity(store: store)
        let vite = listener(5173), db = listener(5432, stack: "Postgres", pid: 60)
        let t0 = Date()
        var cpu: [pid_t: Double] = [50: 1.0, 60: 1.0]
        a.update([vite, db], active: [], cpu: { cpu[$0] }, now: t0)
        a.update([vite, db], active: [], cpu: { cpu[$0] }, now: t0.addingTimeInterval(9 * 3600))
        #expect(abs((a.idle(vite, now: t0.addingTimeInterval(9 * 3600)) ?? 0) - 9 * 3600) < 0.001)
        #expect(a.expired([vite, db], now: t0.addingTimeInterval(9 * 3600)).map(\.port) == [5173])

        cpu[50] = 1.5
        a.update([vite], active: [], cpu: { cpu[$0] }, now: t0.addingTimeInterval(10 * 3600))
        #expect(a.idle(vite, now: t0.addingTimeInterval(10 * 3600)) == 0)

        a.update([vite], active: [5173], cpu: { cpu[$0] }, now: t0.addingTimeInterval(20 * 3600))
        #expect(a.idle(vite, now: t0.addingTimeInterval(20 * 3600)) == 0)

        let pg = Listener(port: 5433, addresses: ["::"], procs: [proc("/x/com.docker.backend", [], pid: 70)], stack: "Docker", project: nil,
                          isSystem: false, container: Container(id: "a", name: "db", image: "postgres:16", project: nil))
        let web = Listener(port: 8080, addresses: ["::"], procs: pg.procs, stack: "Docker", project: nil,
                           isSystem: false, container: Container(id: "b", name: "web", image: "nginx", project: nil))
        #expect(!(Activity.stoppable(pg)))
        #expect(!(Activity.stoppable(web)))
        #expect(Activity.isService(web))

        // A second instance reads what the first one stored.
        #expect(Activity(store: store).idle(vite) != nil)
        a.thresholdHours = 0
        #expect(a.expired([vite], now: t0.addingTimeInterval(99 * 3600)).isEmpty)
    }
}

struct LauncherTests {
    @Test func orphanAndMemoryFormat() {
        let gone = proc("/usr/local/bin/node", ["node", "vite.js"], pid: 30, cwd: "/tmp/portbar-missing-\(UUID().uuidString)")
        let l = Inventory.build([Socket(pid: 30, port: 5173, address: "127.0.0.1")], procs: [30: gone], containers: [:])
        #expect(l[0].orphan)
        #expect(megabytes(412 * 1_048_576) == "412 MB")
        #expect(megabytes(3 * 1_073_741_824 / 2) == "1.5 GB")
        #expect(megabytes(nil) == "")
    }

    @Test func laravelLog() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pb-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createDirectory(atPath: root + "/storage/logs", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root + "/public", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root + "/artisan", contents: nil)
        FileManager.default.createFile(atPath: root + "/storage/logs/laravel-old.log", contents: nil,
                                       attributes: [.modificationDate: Date.distantPast])
        FileManager.default.createFile(atPath: root + "/storage/logs/laravel.log", contents: nil)
        #expect(Launcher.laravelLog(cwd: root + "/public") == root + "/storage/logs/laravel.log")
        #expect(Launcher.laravelLog(cwd: "/tmp") == nil)
    }

    @Test func restartRunsSameCommandAgain() throws {
        let port = UInt16.random(in: 40000...49000)
        let dir = FileManager.default.temporaryDirectory.path
        let python = "/usr/bin/python3"
        #expect(Launcher.spawn(python, [python, "-m", "http.server", String(port), "--bind", "127.0.0.1"], cwd: dir,
                                     env: ["PATH=/usr/bin:/bin"], log: Launcher.logs + "/test.log"))
        var first: Listener?
        for _ in 0..<40 where first == nil { usleep(250_000); first = Inventory.scan().first { $0.port == port } }
        let l = try #require(first)
        #expect(Launcher.restart(l) == nil)
        let second = try #require(Inventory.scan().first { $0.port == port })
        #expect(second.main.pid != l.main.pid)
        #expect(second.main.args == l.main.args)
        #expect(Killer.stop(second).isEmpty)
    }
}

struct PortsTests {
    @Test func dockerStatsParse() {
        let s = Docker.parseStats("abc\t512.5MiB / 7.6GiB\t3.25%\ndef\t1.5GiB / 7.6GiB\t0.00%\n")
        #expect(s["abc"]?.memory == UInt64(512.5 * 1_048_576))
        #expect(s["abc"]?.cpu == 3.25)
        #expect(s["def"]?.memory == UInt64(1.5 * 1_073_741_824))
    }

    @Test func nextFreeSkipsListeningPorts() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) } }
        listen(fd, 1)
        withUnsafeMutablePointer(to: &addr) { _ = $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let taken = UInt16(bigEndian: addr.sin_port)
        #expect(!(Ports.bindable(taken)))
        #expect(Ports.nextFree(from: taken) != taken)
    }
}

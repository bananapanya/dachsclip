import Foundation

// Offline integration test. Only operates on private copies of a signed local release.
// This command-line binary has no versioned Info.plist and behaves like version 0.0.0.
@main
struct LocalUpdate {
    static func main() throws {
        let fm = FileManager.default
        guard CommandLine.arguments.count == 2 else { throw UpdatePackage.Failure.metadata }
        let version = CommandLine.arguments[1]
        guard UpdatePackage.valid(version), UpdatePackage.current == "0.0.0" else { throw UpdatePackage.Failure.version }
        let release = URL(fileURLWithPath:"build/release/\(version)",isDirectory:true)
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:scratch) }
        let dmg = scratch.appendingPathComponent("copy.dmg")
        let app = scratch.appendingPathComponent("DachsClip.app")
        try fm.copyItem(at:release.appendingPathComponent("DachsClip-\(version).dmg"),to:dmg)
        try fm.copyItem(at:release.appendingPathComponent("DachsClip.app"),to:app)
        let staged = try UpdatePackage.unpack(dmg,version:version,near:app)
        defer {
            try? fm.removeItem(at:staged)
            _ = rmdir(staged.deletingLastPathComponent().path)
        }
        func inode(_ url:URL) throws -> UInt64 {
            let attrs = try fm.attributesOfItem(atPath:url.path)
            return (attrs[.systemFileNumber] as! NSNumber).uint64Value
        }
        let original = try inode(app), replacement = try inode(staged)
        do {
            try UpdatePackage.exchange(app,staged:staged,version:"99.0.0")
            fatalError("version mismatch accepted")
        } catch UpdatePackage.Failure.version {}
        guard try inode(app) == original else { fatalError("changed on failure") }
        try UpdatePackage.exchange(app,staged:staged,version:version)
        guard try inode(app) == replacement, try inode(staged) == original, UpdatePackage.trusted(app) else {
            fatalError("unexpected replacement")
        }
        print("PASS: signed DMG, Gatekeeper, staged app, version mismatch rejection and atomic exchange of test copies")
    }
}

import CryptoKit
import Foundation
import Security

/// The key that locks the history. It lives in the login keychain and never in the data folder.
enum VaultKey {
    static let service = "com.bananapanya.dachsclip"
    private static let account = "history-key"
    enum Failure: Error { case keychain(OSStatus) }

    private static func query(_ service: String) -> [CFString:Any] {
        [kSecClass:kSecClassGenericPassword,kSecAttrService:service,kSecAttrAccount:account]
    }
    /// Nil means that no key was ever made. A keychain that refuses to answer is an error, not a missing key.
    static func find(_ service: String) throws -> SymmetricKey? {
        var ask = query(service), raw: CFTypeRef?
        ask[kSecReturnData] = true
        let status = SecItemCopyMatching(ask as CFDictionary,&raw)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = raw as? Data, data.count == 32 else { throw Failure.keychain(status) }
        return SymmetricKey(data:data)
    }
    static func make(_ service: String) throws -> SymmetricKey {
        let key = SymmetricKey(size:.bits256)
        var item = query(service)
        item[kSecAttrLabel] = "DachsClip 기록 암호화 키"
        item[kSecValueData] = key.withUnsafeBytes { Data($0) }
        let status = SecItemAdd(item as CFDictionary,nil)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        return key
    }
    static func remove(_ service: String) { SecItemDelete(query(service) as CFDictionary) }
}

/// Two files for each clip: `.meta` for the list and the search, `.data` for the copied data.
/// Both are sealed with AES-GCM and bound to their name, so one cannot stand in for another.
struct Vault {
    let folder: URL
    let key: SymmetricKey
    private var files: FileManager { .default }

    init(folder: URL, key: SymmetricKey) throws {
        self.folder = folder
        self.key = key
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    }

    /// Opens the folder with its key. If the key is gone the old files can never be read again.
    /// They are moved aside instead of deleted, in case the keychain comes back from a backup.
    static func open(_ folder: URL, service: String) throws -> Vault {
        if let key = try VaultKey.find(service) { return try Vault(folder:folder,key:key) }
        let old = (try? FileManager.default.contentsOfDirectory(atPath:folder.path)) ?? []
        if old.contains(where:{ $0.hasSuffix(".meta") }) {
            let aside = folder.deletingLastPathComponent()
                .appendingPathComponent(folder.lastPathComponent + "-locked-\(Int(Date().timeIntervalSince1970))")
            try FileManager.default.moveItem(at:folder,to:aside)
        }
        return try Vault(folder:folder,key:VaultKey.make(service))
    }

    private func url(_ id: UUID, _ part: String) -> URL { folder.appendingPathComponent(id.uuidString + "." + part) }
    private func seal(_ data: Data, _ id: UUID, _ part: String) throws {
        let box = try AES.GCM.seal(data,using:key,authenticating:Data((id.uuidString + part).utf8))
        guard let sealed = box.combined else { throw CocoaError(.fileWriteUnknown) }
        let target = url(id,part)
        try sealed.write(to:target,options:.atomic)
        try? files.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
    }
    private func unseal(_ id: UUID, _ part: String) throws -> Data {
        let box = try AES.GCM.SealedBox(combined:Data(contentsOf:url(id,part)))
        return try AES.GCM.open(box,using:key,authenticating:Data((id.uuidString + part).utf8))
    }

    /// The data goes first. A list entry never points at data that was not written.
    func save(_ clip: Clip, _ payload: Payload? = nil) throws {
        if let payload {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try seal(encoder.encode(payload),clip.id,"data")
        }
        try seal(JSONEncoder().encode(clip),clip.id,"meta")
    }
    func payload(_ id: UUID) throws -> Payload {
        try PropertyListDecoder().decode(Payload.self,from:unseal(id,"data"))
    }
    func remove(_ id: UUID) {
        try? files.removeItem(at:url(id,"meta"))
        try? files.removeItem(at:url(id,"data"))
    }
    /// Newest first. Files that cannot be read are counted and left where they are.
    func load() -> (clips: [Clip], damaged: Int) {
        let names = (try? files.contentsOfDirectory(atPath:folder.path)) ?? []
        var clips = [Clip](), damaged = 0
        var listed = Set<String>()
        for name in names where name.hasSuffix(".meta") {
            let stem = String(name.dropLast(5))
            listed.insert(stem)
            guard let id = UUID(uuidString:stem) else { continue }
            if let data = try? unseal(id,"meta"), let clip = try? JSONDecoder().decode(Clip.self,from:data), clip.id == id { clips.append(clip) }
            else { damaged += 1 }
        }
        // Data without a list entry is left over from a write that was cut short.
        for name in names where name.hasSuffix(".data") && !listed.contains(String(name.dropLast(5))) {
            if let id = UUID(uuidString:String(name.dropLast(5))) { try? files.removeItem(at:url(id,"data")) }
        }
        return (clips.sorted { $0.used > $1.used },damaged)
    }
}

// AgentUsageDirect · where a reader is saved between runs: one file of the app's, written whole. What is in it is checked by the
// library each time, and a file it refuses is put aside, so an agent that is started again and again never meets it twice.

import AgentUsageExchange
import Foundation
import SafeFS

public struct SnapshotFile: Equatable, Sendable {
    /// The app's folder for it, which is there: it is never made here.
    public var folder: String
    /// "<name>.json", and "<name>.corrupt.json" for one that was refused (the last one only).
    public var name: String
    public init(folder: String, name: String) { self.folder = folder; self.name = name }

    /// A reader's state is a few kilobytes.
    static let max = 4 << 20

    var file: String { name + ".json" }
    var refused: String { name + ".corrupt.json" }

    /// The text saved last. nil: none, or none that can be read (`why`, unless there is simply no file).
    func load() -> (text: String?, why: AgentUsageError?) {
        do {
            let data = try Folder(folder).read(file, max: Self.max)
            // (a NUL would cut the text short on its way to the library)
            guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { return (nil, putAside(data, "not text")) }
            return (text, nil)
        } catch let e as FSError where e.missing { return (nil, nil) } catch {
            // (left where it is: it may be readable again, and the next save replaces it)
            return (nil, Self.error(error))
        }
    }

    /// Keeps a refused file for a look later, out of the way of the next start.
    @discardableResult
    func putAside(_ data: Data, _ why: String) -> AgentUsageError {
        if let f = try? Folder(folder) { try? f.replace(refused, data); try? f.remove(file) }
        return AgentUsageError(.undecodable, why)
    }

    func save(_ text: String) throws(AgentUsageError) {
        do { try Folder(folder).replace(file, Data(text.utf8)) } catch { throw Self.error(error) }
    }

    /// (the step and the system's reason: a folder's path may hold a name)
    private static func error(_ e: any Error) -> AgentUsageError {
        guard let e = e as? FSError else { return AgentUsageError(.internal, "the saved reader") }
        return AgentUsageError(.internal, "the saved reader: \(e.step.rawValue), \(e.code)")
    }
}

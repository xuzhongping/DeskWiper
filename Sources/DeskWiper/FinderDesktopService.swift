import Foundation
import AppKit

enum FinderPermissionStatus: Equatable {
    case unknown
    case authorized
    case denied(String)
}

final class FinderDesktopService {
    private let queue = DispatchQueue(label: "com.deskwiper.finder", qos: .utility)
    private let lock = NSLock()
    private var isWritingBatch = false

    func fetchDesktopIcons(completion: @escaping (Result<[DesktopIconItem], Error>) -> Void) {
        queue.async {
            let scriptSource = """
            tell application "Finder"
                set theItems to items of desktop
                set outLines to {}
                repeat with i from 1 to count of theItems
                    try
                        set itm to item i of theItems
                        set n to name of itm
                        set p to desktop position of itm
                        set end of outLines to (n & tab & (item 1 of p as text) & tab & (item 2 of p as text))
                    end try
                end repeat
                set AppleScript's text item delimiters to linefeed
                return outLines as text
            end tell
            """

            var errorDict: NSDictionary?
            guard let script = NSAppleScript(source: scriptSource) else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "DeskWiper", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法初始化 AppleScript"])))
                }
                return
            }

            let descriptor = script.executeAndReturnError(&errorDict)
            if let err = errorDict {
                let msg = (err[NSAppleScript.errorMessage] as? String) ?? "需要授予 Finder 自动化权限"
                let code = (err[NSAppleScript.errorNumber] as? Int) ?? -1743
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "DeskWiper", code: code, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
                return
            }

            let raw = descriptor.stringValue ?? ""
            var items: [DesktopIconItem] = []
            for line in raw.components(separatedBy: .newlines) where !line.isEmpty {
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 3,
                      let y = Double(parts[parts.count - 1].trimmingCharacters(in: .whitespaces)),
                      let x = Double(parts[parts.count - 2].trimmingCharacters(in: .whitespaces)) else {
                    continue
                }
                let name = parts[0..<(parts.count - 2)].joined(separator: "\t")
                items.append(DesktopIconItem(
                    id: name,
                    x: CGFloat(x),
                    y: CGFloat(y),
                    lastSyncedX: CGFloat(x),
                    lastSyncedY: CGFloat(y)
                ))
            }

            DispatchQueue.main.async {
                completion(.success(items))
            }
        }
    }

    /// Updates a batch of desktop icon positions in Finder.
    /// If `force` is false and a previous write is still executing, this batch is skipped to keep Finder responsive.
    func updateIconPositions(_ updates: [(name: String, point: CGPoint)], force: Bool = false, completion: (() -> Void)? = nil) {
        guard !updates.isEmpty else {
            completion?()
            return
        }

        lock.lock()
        if !force && isWritingBatch {
            lock.unlock()
            return
        }
        isWritingBatch = true
        lock.unlock()

        queue.async { [weak self] in
            defer {
                self?.lock.lock()
                self?.isWritingBatch = false
                self?.lock.unlock()
                if let completion = completion {
                    DispatchQueue.main.async { completion() }
                }
            }

            var lines: [String] = ["tell application \"Finder\""]
            for item in updates {
                let escaped = Self.escapeAppleScriptString(item.name)
                let ix = Int(round(item.point.x))
                let iy = Int(round(item.point.y))
                lines.append("try")
                lines.append("set desktop position of item \"\(escaped)\" of desktop to {\(ix), \(iy)}")
                lines.append("end try")
            }
            lines.append("end tell")

            let source = lines.joined(separator: "\n")
            var errorDict: NSDictionary?
            if let script = NSAppleScript(source: source) {
                script.executeAndReturnError(&errorDict)
            }
        }
    }

    /// Checks whether Finder Desktop has Stacks or auto-sorting enabled (which snaps icons back).
    func checkDesktopAutoSortWarning() -> String? {
        guard let finderDefaults = UserDefaults(suiteName: "com.apple.finder"),
              let desktopSettings = finderDefaults.dictionary(forKey: "DesktopViewSettings") else {
            return nil
        }

        if let groupBy = desktopSettings["GroupBy"] as? String, !groupBy.isEmpty, groupBy.lowercased() != "none" {
            return "检测到桌面已开启「使用叠放」，右键桌面关闭叠放后图标才能自由被推挤。"
        }

        if let iconOpts = desktopSettings["IconViewSettings"] as? [String: Any],
           let arrangeBy = iconOpts["arrangeBy"] as? String,
           arrangeBy != "none" && arrangeBy != "grid" {
            return "检测到桌面排序方式为「\(arrangeBy)」，右键桌面 → 排序方式 → 选择「无」可获得最佳推挤效果。"
        }

        return nil
    }

    private static func escapeAppleScriptString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

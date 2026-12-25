import Darwin
import Foundation

extension CareFiles {
    private static let programFolderExtensions: Set<String> = ["app", "bundle", "framework", "jdk"]
    private static let programHeaders: Set<UInt32> = [
        MH_MAGIC, MH_CIGAM, MH_MAGIC_64, MH_CIGAM_64, FAT_MAGIC, FAT_CIGAM, FAT_MAGIC_64, FAT_CIGAM_64
    ]

    static func isProgramFolder(_ name: String) -> Bool {
        programFolderExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func isProgram(_ fileStat: stat, name: String, in folderFD: Int32, isInProgramFolder: Bool) -> Bool {
        guard fileStat.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH) != 0 else {
            return false
        }
        return isInProgramFolder || canHaveProgramHeader(name, in: folderFD)
    }

    private static func canHaveProgramHeader(_ name: String, in folderFD: Int32) -> Bool {
        let fileFD = openat(folderFD, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fileFD >= 0 else {
            return true
        }
        defer { close(fileFD) }
        var header: UInt32 = 0
        let count = withUnsafeMutableBytes(of: &header) { Darwin.read(fileFD, $0.baseAddress, $0.count) }
        return count < 0 || (count == MemoryLayout<UInt32>.size && programHeaders.contains(header))
    }
}

import Foundation
import Testing
@testable import VetroHost

@Suite("Simulator Control")
struct SimulatorControlTests {
    private let id = "5BA4387B-B5E3-4FCC-9BBD-27B8DBCF85F9"

    @Test("The list gives the name, the system and the state of each simulator")
    func listIsRead() throws {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-3":[
        {"udid":"\(id)","name":"Phone","state":"Shutdown","isAvailable":true,"lastBootedAt":"2026-01-02T03:04:05Z"},
        {"udid":"11111111-1111-4111-8111-111111111111","name":"Pad","state":"Booted"}]}}
        """
        let simulators = try #require(SimulatorControl.simulators(from: Data(json.utf8)))
        #expect(simulators.map(\.name) == ["Phone, iOS 27.3", "Pad, iOS 27.3"])
        #expect(simulators.map(\.isShutDown) == [true, false])
        #expect(simulators.first?.lastUse == Date(timeIntervalSince1970: 1_767_323_045))
        #expect(SimulatorControl.simulators(from: Data("{}".utf8)) == nil)
    }

    @Test("A program with no valid signature never starts [control:clean-simulator-program]")
    func unsignedProgramNeverStarts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appendingPathComponent("simctl")
        let trace = folder.appendingPathComponent("started")
        try Data("#!/bin/sh\ntouch \"\(trace.path)\"\necho '{\"devices\":{}}'\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)

        #expect(SimulatorControl(program: program).list() == nil)
        #expect(!FileManager.default.fileExists(atPath: trace.path))
        #expect(SimulatorControl(program: program, isTrusted: { _ in true }).list()?.isEmpty == true)
        #expect(FileManager.default.fileExists(atPath: trace.path))
    }

    @Test("A delete counts only when the simulator left the list, and a program that hangs ends")
    func deleteNeedsProof() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = "{\"devices\":{\"x.iOS-27-3\":[{\"udid\":\"\(id)\",\"name\":\"Phone\",\"state\":\"Shutdown\"}]}}"
        let still = try script("[ \"$1\" = delete ] && exit 0\necho '\(list)'", in: folder, name: "still")
        let hangs = try script("exec sleep 30", in: folder, name: "hangs")
        let uuid = try #require(UUID(uuidString: id))

        let control = SimulatorControl(program: still, isTrusted: { _ in true })
        #expect(control.delete(uuid, inStep: { start in start()
            return true
        }) == .failed)
        #expect(control.delete(uuid, inStep: { _ in false }) == .notAllowed)
        #expect(SimulatorControl(program: still).delete(uuid, inStep: { _ in true }) == .failed)
        let slow = SimulatorControl(program: hangs, timeLimit: .milliseconds(200), isTrusted: { _ in true })
        #expect(slow.list() == nil)
    }

    private func script(_ body: String, in folder: URL, name: String) throws -> URL {
        let program = folder.appendingPathComponent(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return program
    }
}

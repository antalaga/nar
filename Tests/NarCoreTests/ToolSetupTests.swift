import XCTest
@testable import NarCore

final class ToolSetupTests:XCTestCase {
    func testEmptyExecutableCannotReportReady() throws {
        try temporary { root in
            let name="nar_setup_fixture_"+UUID().uuidString.replacingOccurrences(of:"-",with:""),file=root.appendingPathComponent("tool")
            let variable="NAR_"+name.uppercased()
            try Data().write(to:file);try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:file.path)
            setenv(variable,file.path,1);defer{unsetenv(variable)}
            XCTAssertThrowsError(try Dependencies.executable(name))
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to:file)
            XCTAssertEqual(try Dependencies.executable(name),file)
        }
    }
    func testReadinessRequiresEveryMediaExecutableAndOffice() {
        let names=["ffmpeg","ffprobe","yt-dlp","deno","soffice"]
        for missing in names {
            let status=ToolSetupStatus { $0 == missing ? nil:URL(fileURLWithPath:"/fixture/"+$0) }
            XCTAssertFalse(status.ready)
            XCTAssertEqual(status.missing,missing == "soffice" ? [.office]:[.media])
        }
        XCTAssertEqual(ToolSetupStatus(resolve:{_ in nil}).missing,[.media,.office])
        XCTAssertTrue(ToolSetupStatus(resolve:{URL(fileURLWithPath:"/already-installed/"+$0)}).ready)
    }
    func testRepairPublishesCompleteDirectoryAndKeepsHealthyInstall() throws {
        try temporary { root in
            let target=root.appendingPathComponent("tools"),stage=root.appendingPathComponent("stage")
            try FileManager.default.createDirectory(at:target,withIntermediateDirectories:false)
            try Data("old".utf8).write(to:target.appendingPathComponent("partial"))
            try completeStage(stage,"new")
            try ToolInstallation.publish(stage,to:target,complete:isComplete)
            XCTAssertEqual(try String(contentsOf:target.appendingPathComponent("ready"),encoding:.utf8),"new")
            XCTAssertFalse(FileManager.default.fileExists(atPath:target.appendingPathComponent("partial").path))
            let second=root.appendingPathComponent("second");try completeStage(second,"other")
            try ToolInstallation.publish(second,to:target,complete:isComplete)
            XCTAssertEqual(try String(contentsOf:target.appendingPathComponent("ready"),encoding:.utf8),"new")
            XCTAssertTrue(FileManager.default.fileExists(atPath:second.path))
        }
    }
    func testIncompleteDownloadDoesNotReplaceExistingTools() throws {
        try temporary { root in
            let target=root.appendingPathComponent("tools"),stage=root.appendingPathComponent("stage")
            try completeStage(target,"old")
            try FileManager.default.createDirectory(at:stage,withIntermediateDirectories:false)
            XCTAssertThrowsError(try ToolInstallation.publish(stage,to:target,complete:isComplete))
            XCTAssertEqual(try String(contentsOf:target.appendingPathComponent("ready"),encoding:.utf8),"old")
        }
    }
    func testFailedPublishRollsBackPartialInstallation() throws {
        try temporary { root in
            let target=root.appendingPathComponent("tools"),stage=root.appendingPathComponent("stage")
            try FileManager.default.createDirectory(at:target,withIntermediateDirectories:false)
            try Data("keep".utf8).write(to:target.appendingPathComponent("partial"));try completeStage(stage,"new")
            XCTAssertThrowsError(try ToolInstallation.publish(stage,to:target) { path in
                if path==stage {try? FileManager.default.removeItem(at:stage);return true};return false
            })
            XCTAssertEqual(try String(contentsOf:target.appendingPathComponent("partial"),encoding:.utf8),"keep")
        }
    }
    func testRepairReplacesDanglingToolDirectoryLink() throws {
        try temporary { root in
            let target=root.appendingPathComponent("tools"),stage=root.appendingPathComponent("stage")
            try FileManager.default.createSymbolicLink(atPath:target.path,withDestinationPath:root.appendingPathComponent("unmounted/tools").path)
            try completeStage(stage,"new")
            try ToolInstallation.publish(stage,to:target,complete:isComplete)
            XCTAssertEqual(try String(contentsOf:target.appendingPathComponent("ready"),encoding:.utf8),"new")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path).filter{$0.hasPrefix(".previous-")},[])
        }
    }
    func testOfficeDownloadPrefersPermanentArchiveThenStable() {
        for (architecture,folder) in [(ToolArchitecture.appleSilicon,"/mac/aarch64/"),(.intel,"/mac/x86_64/")] {
            let sources=ExternalToolSetup.officeSources(architecture)
            XCTAssertEqual(sources.map{$0.host},["downloadarchive.documentfoundation.org","download.documentfoundation.org"])
            XCTAssertTrue(sources.allSatisfy{$0.scheme == "https" && $0.pathExtension == "dmg" && $0.path.contains(folder)})
            XCTAssertEqual(ExternalToolSetup.officeDigest(architecture).count,64)
        }
        XCTAssertNotEqual(ExternalToolSetup.officeDigest(.appleSilicon),ExternalToolSetup.officeDigest(.intel))
    }
    func testMediaPackagesMatchEachProcessor() {
        for architecture in [ToolArchitecture.appleSilicon,.intel] {
            let packages=ExternalToolSetup.mediaPackages(architecture)
            XCTAssertEqual(packages.map(\.name),["ffmpeg","ffprobe","yt-dlp","deno"])
            for package in packages {
                XCTAssertTrue(package.url.hasPrefix("https://"),package.name)
                XCTAssertNotNil(package.digest.range(of:"^[0-9a-f]{64}$",options:.regularExpression),package.name)
            }
        }
        let arm=ExternalToolSetup.mediaPackages(.appleSilicon),intel=ExternalToolSetup.mediaPackages(.intel)
        XCTAssertTrue(arm[0].url.hasSuffix("arm.zip") && arm[3].url.contains("aarch64"))
        XCTAssertTrue(intel[0].url.hasSuffix("intel.zip") && intel[3].url.contains("x86_64"))
        XCTAssertEqual(arm[2],intel[2],"yt-dlp is one universal file")
    }
    func testIntelToolsLiveInTheirOwnFolders() {
        XCTAssertEqual(ExternalToolSetup.mediaFolderName(.appleSilicon),"media-v1")
        XCTAssertEqual(ExternalToolSetup.officeFolderName(.appleSilicon),"office-26.8.1")
        XCTAssertNotEqual(ExternalToolSetup.mediaFolderName(.intel),ExternalToolSetup.mediaFolderName(.appleSilicon))
        XCTAssertNotEqual(ExternalToolSetup.officeFolderName(.intel),ExternalToolSetup.officeFolderName(.appleSilicon))
    }
    func testDownloadSourcesFallBackInOrderAndStopAtFirstSuccess() async throws {
        var tried:[Int]=[]
        try await ExternalToolSetup.firstAvailable([1,2,3],token:CancellationToken()) { source in
            tried.append(source);if source == 1 { throw NarError.failed("404") }
        }
        XCTAssertEqual(tried,[1,2])
        tried=[]
        do {
            try await ExternalToolSetup.firstAvailable([1,2],token:CancellationToken()) { tried.append($0);throw NarError.failed("source \($0)") }
            XCTFail("Every source failed.")
        } catch { XCTAssertEqual(error.localizedDescription,"source 2") }
        XCTAssertEqual(tried,[1,2])
    }
    func testCancelledDownloadDoesNotTryNextSource() async {
        for failure:Error in [CancellationError(),URLError(.cancelled),NarError.cancelled] {
            var tried:[Int]=[]
            do {
                try await ExternalToolSetup.firstAvailable([1,2],token:CancellationToken()) { tried.append($0);throw failure }
                XCTFail("Cancellation must propagate.")
            } catch {}
            XCTAssertEqual(tried,[1])
        }
        let token=CancellationToken();var tried:[Int]=[]
        do {
            try await ExternalToolSetup.firstAvailable([1,2],token:token) { tried.append($0);token.cancel();throw NarError.failed("interrupted") }
            XCTFail("Cancellation must propagate.")
        } catch { if case NarError.cancelled=error {} else { XCTFail("\(error)") } }
        XCTAssertEqual(tried,[1])
    }
    private func isComplete(_ directory:URL)->Bool { FileManager.default.fileExists(atPath:directory.appendingPathComponent("ready").path) }
    private func completeStage(_ path:URL,_ content:String)throws {
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false)
        try Data(content.utf8).write(to:path.appendingPathComponent("ready"))
    }
    private func temporary(_ run:(URL)throws->Void)throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) };try run(root)
    }
}

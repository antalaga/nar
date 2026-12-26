import Foundation

/// Copies a file or folder with everything macOS keeps about it, reports progress, and stops in the middle of a large file.
final class FileCopy {
    private let total:Int64,token:CancellationToken,progress:(Double)->Void
    private var finished:Int64=0,current:Int64=0,reported = -1.0
    private var problem:Int32=0

    init(total:Int64,token:CancellationToken,progress:@escaping (Double)->Void) { self.total=total;self.token=token;self.progress=progress }

    func copy(_ source:URL,to target:URL) throws {
        try token.check()
        guard let state=copyfile_state_alloc() else { throw NarError.failed("Could not copy \(source.lastPathComponent).") }
        defer { copyfile_state_free(state) }
        let callback:copyfile_callback_t={ what,stage,state,_,_,context in
            Unmanaged<FileCopy>.fromOpaque(context!).takeUnretainedValue().step(what,stage,state)
        }
        copyfile_state_set(state,UInt32(COPYFILE_STATE_STATUS_CB),unsafeBitCast(callback,to:UnsafeRawPointer.self))
        copyfile_state_set(state,UInt32(COPYFILE_STATE_STATUS_CTX),Unmanaged.passUnretained(self).toOpaque())
        let code=copyfile(source.path,target.path,state,copyfile_flags_t(COPYFILE_ALL|COPYFILE_RECURSIVE|COPYFILE_NOFOLLOW))
        let failure=errno
        try token.check()
        guard code == 0 else {
            let reason=problem != 0 ? problem:failure
            throw NSError(domain:NSPOSIXErrorDomain,code:Int(reason),userInfo:[NSLocalizedDescriptionKey:"Could not copy \(source.lastPathComponent): \(String(cString:strerror(reason)))."])
        }
    }

    private func step(_ what:Int32,_ stage:Int32,_ state:copyfile_state_t?)->Int32 {
        let failure=errno
        if token.isCancelled { return Int32(COPYFILE_QUIT) }
        if stage == Int32(COPYFILE_ERR) {
            // Some disks cannot keep every Finder detail. The file itself must be complete.
            if what == Int32(COPYFILE_COPY_XATTR) { return Int32(COPYFILE_CONTINUE) }
            problem=failure;return Int32(COPYFILE_QUIT)
        }
        if what == Int32(COPYFILE_COPY_DATA),stage == Int32(COPYFILE_PROGRESS) {
            var copied:off_t=0
            copyfile_state_get(state,UInt32(COPYFILE_STATE_COPIED),&copied)
            current=copied;report()
        } else if what == Int32(COPYFILE_RECURSE_FILE),stage == Int32(COPYFILE_FINISH) {
            finished += current;current=0
        }
        return Int32(COPYFILE_CONTINUE)
    }

    /// One report for each percent is enough for the progress bar.
    private func report() {
        guard total>0 else { return }
        let value=min(1,Double(finished+current)/Double(total))
        if value-reported >= 0.01 { reported=value;progress(value) }
    }
}

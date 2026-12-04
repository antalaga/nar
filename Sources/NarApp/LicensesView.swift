import SwiftUI

/// Settings › About › Versions and licenses.
struct LicensesView:View {
    @Environment(\.dismiss) private var dismiss
    private var version:String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Development" }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Text("Versions and licenses").font(.system(size:18,weight:.bold,design:.rounded))
                Spacer()
                Button(L10n.text("Done")) { dismiss() }.buttonStyle(NarButtonStyle(.secondary,compact:true)).keyboardShortcut(.defaultAction)
            }.padding(20)
            Divider()
            ScrollView { VStack(alignment:.leading,spacing:18) {
                NarPageHeading(title:"Nar",subtitle:"Version \(version)").padding(.bottom,4)
                section("Nar",[
                    "Apache License, Version 2.0.",
                    "Copyright 2026 Nar contributors.",
                    "The full license is in the repository at LICENSE."
                ])
                section("Bundled with Nar",[
                    "ExifTool 13.59, Artistic License or GPL, copyright Phil Harvey. A copy with its manual, tests and Windows files removed is included; its LICENSE is inside the app.",
                    "pdf-lib, MIT License, copyright 2019 Andrew Dillon and contributors. Used for PDF pages.",
                    "Narplayer is a separate app and is not included. Its license is in its own repository."
                ])
                section("Optional downloads",[
                    "FFmpeg and ffprobe, GPL 2.0 or later, from the FFmpeg developers.",
                    "LibreOffice 26.8.1, MPL 2.0 and included third-party licenses, from The Document Foundation.",
                    "yt-dlp 2026.08.19, GPLv3 or later.",
                    "Deno 2.9.7, MIT License and included dependency licenses."
                ])
                section("Apple frameworks",[
                    "Nar uses macOS frameworks, including AppKit, AVFoundation, CoreGraphics, CoreText, PDFKit, QuickLook and Security. They are not bundled by Nar."
                ])
                Divider()
                HStack(spacing:18) {
                    Link("ExifTool",destination:URL(string:"https://exiftool.org/")!)
                    Link("pdf-lib",destination:URL(string:"https://github.com/Hopding/pdf-lib")!)
                    Link("FFmpeg",destination:URL(string:"https://ffmpeg.org/")!)
                    Link("LibreOffice",destination:URL(string:"https://www.libreoffice.org/")!)
                    Link("yt-dlp",destination:URL(string:"https://github.com/yt-dlp/yt-dlp")!)
                    Link("Deno",destination:URL(string:"https://deno.com/")!)
                }.font(.callout)
            }.padding(24).frame(maxWidth:.infinity,alignment:.leading) }
        }.frame(width:560,height:600).background(NarPalette.canvas).tint(.nar)
    }
    private func section(_ title:String,_ lines:[String])->some View {
        VStack(alignment:.leading,spacing:7) {
            LText(title).font(.system(size:13,weight:.semibold,design:.rounded)).foregroundStyle(NarPalette.goldInk)
            ForEach(lines,id:\.self) { line in
                Text(verbatim:line).font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

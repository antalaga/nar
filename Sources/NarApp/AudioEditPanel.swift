import SwiftUI
import AppKit
import AVFoundation
import NarCore

/// The parts of Edit Audio. One is open at a time, and it decides what a drag on the waveform does.
enum AudioSection:String,CaseIterable,Identifiable {
    case trim,volume,speed,mute,channels
    var id:String { rawValue }
    var title:String {
        switch self { case .trim:return "Trim";case .volume:return "Volume";case .speed:return "Speed";case .mute:return "Mute parts";case .channels:return "Mono or stereo" }
    }
    var symbol:String {
        switch self { case .trim:return "scissors";case .volume:return "speaker.wave.2";case .speed:return "speedometer";case .mute:return "speaker.slash";case .channels:return "headphones" }
    }
    /// The section a single-audio tool opens in Edit Audio.
    static func forTool(_ tool:ToolKind)->AudioSection? {
        switch tool { case .trimAudio:return .trim;case .normalizeAudio:return .volume;case .audioChannels:return .channels;case .redactAudio:return .mute;default:return nil }
    }
}

extension ToolEditor {
    var audioEditor:Bool { tool == .editAudio }
    var audioEdited:Bool {
        let end=options.end ?? duration
        return options.start>0.001 || end<duration-0.001 || (options.fadeIn ?? 0)>0 || (options.fadeOut ?? 0)>0 || options.trimSilence
            || abs((options.volume ?? 1)-1)>0.001 || options.normalizeLoudness == true || abs(options.speed-1)>0.0001
            || !options.audioRedactions.isEmpty || options.outputChannels != nil
    }

    // MARK: Waveform pane

    var audioPane:some View {
        VStack(alignment:.leading,spacing:14) {
            ZStack {
                RoundedRectangle(cornerRadius:16,style:.continuous).fill(NarPalette.surface)
                if waveform.isEmpty { ProgressView().controlSize(.small) }
                else {
                    AudioWaveformView(peaks:waveform,duration:duration,current:playhead,
                                      // Tinted only when something is trimmed.
                                      selection:options.start>0.001 || (options.end ?? duration)<duration-0.001 ? TimeRange(start:options.start,end:options.end ?? duration):nil,redactions:options.audioRedactions,
                                      rangeEnabled:audioSection == .trim || audioSection == .mute,onSeek:seek,onRange:{ start,end in
                        if audioSection == .mute { options.audioRedactions.append(TimeRange(start:start,end:end)) }
                        else { setTrimRange(TimeRange(start:start,end:end)) }
                    }).padding(14)
                }
                // The player draws nothing for sound; it is here so the time keeps updating.
                if let player { VideoLayerView(player:player,onTime:updatePlayhead,onPlayback:{isPlaying=$0}).frame(width:1,height:1).opacity(0).id(ObjectIdentifier(player)) }
            }.frame(maxWidth:.infinity,minHeight:160,maxHeight:.infinity)
            transportBar
            if audioSection == .mute,!options.audioRedactions.isEmpty {
                VStack(spacing:4) {
                    ForEach(Array(options.audioRedactions.enumerated()),id:\.offset) { i,part in
                        HStack(spacing:8) {
                            Text(verbatim:"\(i+1)").font(.system(size:10,weight:.bold).monospacedDigit()).foregroundStyle(.secondary).frame(width:18)
                            MediaTimeRangeLane(duration:duration,current:playhead,ranges:[part],label:"",onSeek:seek,onChange:{ _,range in guard options.audioRedactions.indices.contains(i) else { return };options.audioRedactions[i]=range })
                        }
                    }
                }
            }
            previewCaption
        }.padding(20)
    }

    /// Plays the muted parts silent and the level up to 100%, so the result can be heard while editing.
    func applyAudioPreview() {
        guard audioEditor,let item=player?.currentItem,!processedPlayback else { return }
        player?.volume=Float(min(1,options.volume ?? 1))
        guard !options.audioRedactions.isEmpty,let track=item.asset.tracks(withMediaType:.audio).first else { item.audioMix=nil;return }
        let parameters=AVMutableAudioMixInputParameters(track:track)
        parameters.setVolume(1,at:.zero)
        for part in options.audioRedactions.sorted(by:{ $0.start<$1.start }) {
            parameters.setVolume(0,at:CMTime(seconds:part.start,preferredTimescale:600))
            parameters.setVolume(1,at:CMTime(seconds:part.end,preferredTimescale:600))
        }
        let mix=AVMutableAudioMix();mix.inputParameters=[parameters];item.audioMix=mix
    }

    // MARK: Panel

    func openAudioSection(_ next:AudioSection?) { audioSection=next }
    func audioSummary(_ part:AudioSection)->String {
        switch part {
        case .trim:
            let end=options.end ?? duration
            return options.start>0.001 || end<duration-0.001 ? timeLabel(max(0,end-options.start)):""
        case .volume:
            let level=abs((options.volume ?? 1)-1)>0.001 ? "\(Int(((options.volume ?? 1)*100).rounded()))%":""
            return [level,options.normalizeLoudness == true ? "Even":""].filter { !$0.isEmpty }.joined(separator:" · ")
        case .speed: return abs(options.speed-1)<0.0001 ? "":"\(options.speed.formatted(.number.precision(.fractionLength(0...2))))×"
        case .mute: let n=options.audioRedactions.count;return n == 0 ? "":n == 1 ? "1 part":"\(n) parts"
        case .channels: return options.outputChannels == 1 ? "Mono":options.outputChannels == 2 ? "Stereo":""
        }
    }
    func audioSectionHeader(_ part:AudioSection)->some View {
        let open=audioSection == part,summary=audioSummary(part)
        return Button { withAnimation(NarMotion.enabled ? .easeOut(duration:0.16):nil) { openAudioSection(open ? nil:part) } } label:{
            HStack(spacing:10) {
                Image(systemName:part.symbol).font(.system(size:13,weight:.medium)).frame(width:20).foregroundStyle(open ? NarPalette.goldInk:Color.secondary)
                LText(part.title).font(.system(size:13,weight:open ? .semibold:.medium))
                Spacer()
                if !summary.isEmpty { LText(summary).font(.system(size:11).monospacedDigit()).foregroundStyle(open ? NarPalette.goldInk:Color.secondary) }
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180:0))
            }.padding(.vertical,11).padding(.horizontal,12).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(open ? .isSelected:[])
    }
    var audioEditControls:some View {
        VStack(spacing:0) {
            ForEach(Array(AudioSection.allCases.enumerated()),id:\.element) { index,part in
                if index>0 { Divider() }
                audioSectionHeader(part)
                if audioSection == part { audioSectionContent(part).padding(.horizontal,12).padding(.top,4).padding(.bottom,18) }
            }
        }.background(NarPalette.surface,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(NarPalette.border,lineWidth:1))
    }
    @ViewBuilder func audioSectionContent(_ part:AudioSection)->some View {
        switch part {
        case .trim:
            VStack(alignment:.leading,spacing:18) {
                trimVideoControls
                Toggle(isOn:$options.trimSilence) { LText("Cut silence at the start and end") }.toggleStyle(.checkbox)
            }
        case .volume:
            VStack(alignment:.leading,spacing:16) {
                HStack(spacing:12) {
                    LText("Level").font(.system(size:12))
                    Spacer()
                    Button { setVolume((options.volume ?? 1)-0.1) } label:{ Image(systemName:"minus").frame(width:18) }.disabled((options.volume ?? 1) <= 0.001).accessibilityLabel(L10n.text("Quieter"))
                    Text(Int(((options.volume ?? 1)*100).rounded()),format:.percent).font(.system(size:15,weight:.semibold).monospacedDigit()).frame(minWidth:54)
                    Button { setVolume((options.volume ?? 1)+0.1) } label:{ Image(systemName:"plus").frame(width:18) }.disabled((options.volume ?? 1) >= 1.999).accessibilityLabel(L10n.text("Louder"))
                }
                Toggle(isOn:Binding(get:{ options.normalizeLoudness == true },set:{ options.normalizeLoudness=$0 ? true:nil })) { LText("Even out loud and quiet parts") }.toggleStyle(.checkbox)
            }
        case .speed:
            slider("Playback speed",value:Binding(get:{ options.speed },set:{ setSpeed(($0*20).rounded()/20) }),range:0.5...2,unit:"×")
        case .mute:
            VStack(alignment:.leading,spacing:14) {
                ChipRow(options:[("mute","Silence"),("bleep","Beep")],selection:$options.audioMode,minimumWidth:90)
                if options.audioRedactions.isEmpty {
                    LText("Drag on the waveform to choose a part.").font(.system(size:11)).foregroundStyle(.secondary)
                } else {
                    VStack(spacing:6) {
                        ForEach(Array(options.audioRedactions.enumerated()),id:\.offset) { i,part in
                            HStack(spacing:6) {
                                Text(verbatim:"\(i+1)").font(.system(size:11,weight:.bold).monospacedDigit()).frame(width:18)
                                Text(verbatim:"\(timeLabel(part.start)) – \(timeLabel(part.end))").font(.system(size:11).monospacedDigit())
                                Spacer(minLength:4)
                                Button { options.audioRedactions[i].start=min(playhead,part.end-0.05) } label:{ Image(systemName:"arrow.right.to.line") }.help(L10n.text("Start at the playhead"))
                                Button { options.audioRedactions[i].end=max(playhead,part.start+0.05) } label:{ Image(systemName:"arrow.left.to.line") }.help(L10n.text("End at the playhead"))
                                Button { options.audioRedactions.remove(at:i) } label:{ Image(systemName:"trash") }.help(L10n.text("Remove this part"))
                            }.buttonStyle(NarButtonStyle(.quiet,compact:true)).padding(.horizontal,8).padding(.vertical,4)
                                .background(NarPalette.surface,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                                .contentShape(Rectangle()).onTapGesture { seek(part.start) }
                        }
                    }
                    Button { options.audioRedactions=[] } label:{ LText("Clear all") }
                }
            }
        case .channels:
            ChipRow(options:[(0,"Keep as is"),(1,"Mono"),(2,"Stereo")],selection:Binding(get:{ options.outputChannels ?? 0 },set:{ options.outputChannels=$0 == 0 ? nil:$0 }),minimumWidth:80)
        }
    }
}

import SwiftUI
import UIKit

private struct DesignEditorInput:Identifiable {
    let id=UUID()
    let vendor:SpoolDesignVendor,revision:Int
    let original:SpoolDesignProfile?
    var suggestedName="",suggestedHex="BFC4CA"
    var suggestedStyle:SpoolBodyStyle = .opaque
    var suggestedSpokes:Int?=nil
}
private func designColor(_ hex:String)->Color {
    guard let rgb=FilamentColor.parse(hex) else{return .gray}
    return Color(.sRGB,red:Double(rgb.red)/255,green:Double(rgb.green)/255,blue:Double(rgb.blue)/255,opacity:1)
}
private func designHex(_ color:Color)->String? {
    var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
    guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return nil}
    func byte(_ value:CGFloat)->Int{Int((max(0,min(1,value))*255).rounded())}
    return String(format:"%02X%02X%02X",byte(r),byte(g),byte(b))
}
@MainActor private struct DesignPendingStatus:View {
    @ObservedObject var model:Lager
    @State private var discard=false
    var body:some View {
        if let job=model.appearancePending {
            VStack(alignment:.leading,spacing:8) {
                Text(model.appearanceDisplayStatus).font(.caption).fixedSize(horizontal:false,vertical:true)
                if job.conflicted {
                    Button(job.receipt==nil ? "Abgelehnten Vorgang abschließen":"Überholten Vorgang lokal abschließen",role:.destructive){discard=true}
                        .confirmationDialog("Nur den lokalen Designvorgang abschließen?",isPresented:$discard){
                            Button("Abschließen",role:.destructive){model.discardSpoolAppearanceConflict();Task{await model.loadSpoolAppearance(force:true)}}
                            Button("Abbrechen",role:.cancel){}
                        }message:{Text("Zentrale Designs werden dadurch nicht verändert.")}
                }else{Button(job.receipt==nil ? "Denselben Designvorgang prüfen":"Nur Rückbestätigung prüfen"){Task{await model.retrySpoolAppearance()}}.disabled(model.appearanceMutationBusy || model.verifiedServerID != job.operation.serverID)}
            }
        }
    }
}

/// Named appearance profiles are separate from product, label and stock fields.
@MainActor struct NativeSpoolAppearanceManager:View {
    @State private var submitting=false
    @ObservedObject var model:Lager
    @AppStorage("filamentlager.spoolBodyColors") private var localColors=""
    @AppStorage("filamentlager.spoolShape") private var localShape="automatic"
    @State private var chosenVendor=""
    @State private var editor:DesignEditorInput?
    @State private var deletion:SpoolDesignProfile?
    @State private var deletionRevision:Int?
    @State private var managerNote=""
    @State private var confirmDelete=false
    private var state:SpoolDesignState?{model.spoolAppearance}
    private var vendor:SpoolDesignVendor? {
        state?.vendors.first{$0.id==chosenVendor} ?? state?.vendors.first
    }
    var body:some View {
        Form {
            Section("Spulendesigns") {
                Text(model.appearanceDisplayStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if model.appearanceReadBusy || model.appearanceMutationBusy{ProgressView("Designs werden geprüft …")}
                Button("Zentrale Designs aktualisieren"){Task{await model.loadSpoolAppearance(force:true)}}.disabled(model.appearanceReadBusy || model.appearanceMutationBusy)
                DesignPendingStatus(model:model)
                if !managerNote.isEmpty{Text(managerNote).font(.caption).foregroundStyle(.orange)}
                Text("Nur das Aussehen von Spulenkörper und Form. Filamentfarbe, Gewicht, Bestand und Drucker bleiben unverändert.").font(.caption)
            }
            if let state=state,let vendor=vendor {
                Section("Hersteller") {
                    Picker("Hersteller",selection:Binding(get:{vendor.id},set:{chosenVendor=$0})){
                        ForEach(state.vendors){v in Text(v.name).tag(v.id)}
                    }
                    if let profile=state.defaultProfile(vendorID:vendor.vendorID){
                        Text("Herstellerstandard: "+profile.name).font(.caption)
                        Button("Herstellerstandard aufheben"){applyDefault(nil,state:state,vendor:vendor)}.disabled(!model.spoolAppearanceReady)
                    }else{Text("Kein zentraler Standard – lokale Darstellung als Rückfall.").font(.caption)}
                }
                Section("Gespeicherte Designs") {
                    ForEach(state.profiles(for:vendor)){profile in
                        VStack(alignment:.leading,spacing:8){
                            HStack{
                                SpoolGlyph(colors:model.stock.first(where:{$0.filament?.vendor?.id==vendor.vendorID})?.filament?.colors ?? [],vendor:vendor.name,spoolDesign:SpoolDesignVisual(profile:profile,vendorName:vendor.name))
                                VStack(alignment:.leading){Text(profile.name).font(.headline);Text("#"+profile.bodyHex+" · "+profile.materialDisplay+" · "+profile.bodyStyle.display).font(.caption)}
                                Spacer()
                                if state.defaultProfile(vendorID:vendor.vendorID)?.profileID==profile.profileID{Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Herstellerstandard")}
                            }
                            HStack{
                                Button("Bearbeiten"){editor=DesignEditorInput(vendor:vendor,revision:state.revision,original:profile)}
                                if state.defaultProfile(vendorID:vendor.vendorID)?.profileID != profile.profileID{Button("Als Standard"){applyDefault(profile.profileID,state:state,vendor:vendor)}}
                                Button("Löschen",role:.destructive){deletion=profile;deletionRevision=state.revision;confirmDelete=true}
                            }.buttonStyle(.borderless).font(.caption).disabled(!model.spoolAppearanceReady)
                        }
                    }
                    Button("Neues Spulendesign"){editor=DesignEditorInput(vendor:vendor,revision:state.revision,original:nil)}.disabled(!model.spoolAppearanceReady || state.profiles.count>=64 || state.profiles(for:vendor).count>=16)
                }
                migration(state:state,vendor:vendor)
            }else{
                Section("Lokale Darstellung"){
                    Text("Offline oder auf einem älteren Server bleiben die bisherigen lokalen Herstellerfarben und Spulensymbole in Darstellung verfügbar. Es werden keine zentralen Designs geraten oder überschrieben.").font(.caption).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.disabled(submitting || model.appearanceMutationBusy).overlay{if submitting || model.appearanceMutationBusy{ProgressView("Design wird gespeichert …")}}.navigationTitle("Spulendesigns")
        .task{await model.loadSpoolAppearance(force:true)}
        .sheet(item:$editor){input in NativeSpoolDesignEditor(model:model,input:input)}
        .confirmationDialog("Gespeichertes Spulendesign löschen?",isPresented:$confirmDelete){
            Button("Design löschen",role:.destructive){
                guard !submitting,!model.appearanceMutationBusy else{return}
                guard let p=deletion,let s=state,s.revision==deletionRevision else{managerNote="Designstand geändert. Bitte nochmals bewusst auswählen.";return};guard let op=SpoolDesignOperation.make(state:s,action:.deleteProfile,profileID:p.profileID) else{return}
                submitting=true;Task{await model.saveSpoolAppearance(op);submitting=false}
            }
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Ein verwendetes Design kann erst nach Aufheben seiner Zuordnungen gelöscht werden.")}
    }
    private func applyDefault(_ profileID:String?,state:SpoolDesignState,vendor:SpoolDesignVendor){
        guard !submitting,!model.appearanceMutationBusy,let op=SpoolDesignOperation.make(state:state,action:.setDefault,vendor:vendor,profileID:profileID) else{return}
        submitting=true;Task{await model.saveSpoolAppearance(op);submitting=false}
    }
    @ViewBuilder private func migration(state:SpoolDesignState,vendor:SpoolDesignVendor)->some View {
        let local=SpoolBodyAppearance.preset(for:vendor.name,encoded:localColors)
        if local != .automatic {
            Section("Migration aus lokaler Darstellung"){
                Text("Lokale Vorgabe: "+local.label+". Sie bleibt auf diesem Gerät erhalten. Als neues benanntes Design übernehmen und bei Bedarf anschließend bewusst als Standard wählen. Ein vorhandener zentraler Standard wird nicht überschrieben.").font(.caption)
                Button("Lokale Vorgabe als neues Design übernehmen"){
                    let hex:String
                    switch local{case .white:hex="F0F0EB";case .black:hex="212429";case .blue:hex="2957A8";case .gray:hex="999EA3";case .clear:hex="BFC4CA";case .automatic:hex="BFC4CA"}
                    editor=DesignEditorInput(vendor:vendor,revision:state.revision,original:nil,suggestedName:"Lokal "+local.label,suggestedHex:hex,suggestedStyle:local == .clear ? .clear:.opaque,suggestedSpokes:Int(localShape))
                }.disabled(!model.spoolAppearanceReady || state.profiles.count>=64 || state.profiles(for:vendor).count>=16)
            }
        }
    }
}
@MainActor private struct NativeSpoolDesignEditor:View {
    @ObservedObject var model:Lager
    let input:DesignEditorInput
    @Environment(\.dismiss) private var dismiss
    @State private var profileID:String
    @State private var name:String
    @State private var hex:String
    @State private var bodyColor:Color
    @State private var style:SpoolBodyStyle
    @State private var material:SpoolBodyMaterial?
    @State private var spokes:Int
    @State private var note=""
    @State private var saving=false
    init(model:Lager,input:DesignEditorInput){
        self.model=model;self.input=input
        let p=input.original
        _profileID=State(initialValue:p?.profileID ?? UUID().uuidString.lowercased())
        _name=State(initialValue:p?.name ?? input.suggestedName)
        let h=p?.bodyHex ?? input.suggestedHex
        _hex=State(initialValue:h);_bodyColor=State(initialValue:designColor(h))
        _style=State(initialValue:p?.bodyStyle ?? input.suggestedStyle)
        _material=State(initialValue:p?.bodyMaterial)
        _spokes=State(initialValue:p?.spokes ?? input.suggestedSpokes ?? 0)
    }
    private var draft:SpoolDesignProfile {
        let value=hex.trimmingCharacters(in:.whitespacesAndNewlines)
        let clean=value.hasPrefix("#") ? String(value.dropFirst()):value
        return SpoolDesignProfile(profileID:profileID,vendorID:input.vendor.vendorID,vendorIdentity:input.vendor.vendorIdentity,name:SpoolDesignProfile.normalizedName(name),bodyHex:clean.uppercased(),bodyStyle:style,spokes:spokes==0 ? nil:spokes,bodyMaterial:material)
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(input.vendor.name){
                    TextField("Designname",text:$name)
                    ColorPicker("Spulenkörper",selection:$bodyColor,supportsOpacity:false)
                        .onChange(of:bodyColor){value in if let h=designHex(value){hex=h}}
                    TextField("RGB HEX",text:$hex).textInputAutocapitalization(.characters).autocorrectionDisabled().onChange(of:hex){value in if (value.utf8.count==6 || (value.hasPrefix("#") && value.utf8.count==7)),FilamentColor.parse(value) != nil{bodyColor=designColor(value)}}
                    if model.spoolAppearance?.capability.supportsBodyMaterial==true {
                        Picker("Spulenmaterial",selection:Binding(get:{material ?? .unknown},set:{material=$0})){
                            ForEach(SpoolBodyMaterial.allCases,id:\.rawValue){Text($0.display).tag($0)}
                        }
                        Text("Kunststoff und Pappe können beide Einwegspulen sein. Das Material ist nur die Darstellung, nicht der Spulentyp.").font(.caption).foregroundStyle(.secondary)
                    }else{Text("Spulenmaterial erst mit kompatiblem Server verfügbar.").font(.caption).foregroundStyle(.secondary)}
                    Picker("Transparenz",selection:$style){ForEach(SpoolBodyStyle.allCases,id:\.rawValue){Text($0.display).tag($0)}}
                    Picker("Spulenform",selection:$spokes){Text("Automatisch").tag(0);ForEach([3,4,5,6],id:\.self){Text("\($0) Speichen").tag($0)}}
                }
                Section("Vorschau – Körper und Filament getrennt"){
                    HStack{
                        SpoolGlyph(colors:model.stock.first(where:{$0.filament?.vendor?.id==input.vendor.vendorID})?.filament?.colors ?? [],vendor:input.vendor.name,spoolDesign:SpoolDesignVisual(profile:draft,vendorName:input.vendor.name)).scaleEffect(1.6).frame(width:64,height:64)
                        VStack(alignment:.leading){Text("Spulenkörper "+draft.materialDisplay+" #"+draft.bodyHex);Text("Wicklung bleibt die tatsächliche Filamentfarbe.").font(.caption)}
                    }
                }
                Section {
                    Button("Spulendesign zentral speichern"){save()}.disabled(saving || !draft.valid || !model.spoolAppearanceReady)
                    if !note.isEmpty{Text(note).font(.caption).foregroundStyle(.orange)}
                    Text(model.appearanceDisplayStatus).font(.caption)
                    DesignPendingStatus(model:model)
                }
            }.disabled(saving).overlay{if saving{ProgressView("Design wird gespeichert …")}}.formKeyboard().navigationTitle(input.original==nil ? "Neues Spulendesign":"Spulendesign bearbeiten")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving || model.appearanceMutationBusy)}}
        }.interactiveDismissDisabled(saving || model.appearanceMutationBusy)
    }
    private func save(){
        guard !saving,let state=model.spoolAppearance,state.revision==input.revision else{note="Der zentrale Designstand hat sich geändert. Bitte neu laden und bewusst erneut auswählen.";return}
        guard let op=SpoolDesignOperation.make(state:state,action:.upsertProfile,profile:draft) else{return}
        saving=true;Task{await model.saveSpoolAppearance(op);saving=false;if model.appearancePending==nil,model.spoolAppearance?.matches(op)==true{dismiss()}}
    }
}
@MainActor struct NativeSpoolDesignChoice:View {
    @ObservedObject var model:Lager
    let origin:String,spoolID:Int
    var expectedServerID:String?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var selected=""
    @State private var initialized=false
    @State private var initialRevision:Int?
    @State private var initialTarget:SpoolDesignTarget?
    @State private var choiceNote=""
    @State private var saving=false
    private var spool:Spool?{guard model.origin==origin,expectedServerID==nil || model.verifiedServerID==expectedServerID else{return nil};return model.stock.first(where:{$0.id==spoolID && $0.archived != true})}
    private var available:[SpoolDesignProfile]{model.spoolAppearance?.profiles.compactMap{model.spoolAppearance?.liveProfile($0.profileID)} ?? []}
    private func name(_ p:SpoolDesignProfile,state:SpoolDesignState)->String{(state.vendors.first(where:{$0.vendorID==p.vendorID && $0.vendorIdentity==p.vendorIdentity})?.name ?? "")+" · "+p.name}
    var body:some View {
        NavigationStack{
            Form{
                if let s=spool {
                    Section("Rolle"){Text(s.hl+" · "+s.title)}
                    if let state=model.spoolAppearance,let target=model.spoolDesignTarget(s){
                        Section(target.kind=="carrier" ? "Wiederverwendbarer Träger":"Diese physische Rolle"){
                            Text(target.kind=="carrier" ? "Das ausgewählte Körperdesign bleibt am HC-Träger auch bei einem späteren Refill.":"Das Körperdesign gilt nur für diese eindeutige Rolle.").font(.caption)
                            Picker("Spulendesign",selection:$selected){
                                Text("Herstellerstandard").tag("")
                                ForEach(available){p in Text(name(p,state:state)).tag(p.profileID)}
                            }
                            if let p=selected.isEmpty ? state.defaultProfile(vendorID:s.filament?.vendor?.id):state.liveProfile(selected),let v=state.vendors.first(where:{$0.vendorID==p.vendorID && $0.vendorIdentity==p.vendorIdentity}){
                                HStack{
                                    SpoolGlyph(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:SpoolDesignVisual(profile:p,vendorName:v.name)).scaleEffect(1.5).frame(width:60,height:60)
                                    Text(name(p,state:state)+" · "+p.materialDisplay+" · Filament unverändert").font(.caption)
                                }
                            }
                            Button("Design für diese Rolle / diesen Träger speichern"){
                                guard !saving,!model.appearanceMutationBusy else{return}
                                guard initialRevision==state.revision,initialTarget==target else{choiceNote="Design oder physische Rolle wurde inzwischen geändert. Stand neu prüfen und bewusst erneut auswählen.";return}
                                if let op=SpoolDesignOperation.make(state:state,action:.setOverride,profileID:selected.isEmpty ? nil:selected,target:target){
                                    saving=true;Task{await model.saveSpoolAppearance(op);saving=false;if model.appearancePending==nil,model.spoolAppearance?.matches(op)==true{dismiss()}}
                                }
                            }.disabled(saving || !model.spoolAppearanceReady || (!selected.isEmpty && state.liveProfile(selected)==nil))
                        }
                    }else{Text("Zentraler Zielträger oder Serverstand fehlt. Lokale Darstellung bleibt verfügbar.").font(.caption)}
                }else{Text("Rolle nicht mehr eindeutig.")}
                Section("Status"){Text(model.appearanceDisplayStatus).font(.caption);if !choiceNote.isEmpty{Text(choiceNote).font(.caption).foregroundStyle(.orange)};DesignPendingStatus(model:model);Button("Zentralen Stand prüfen und Auswahl aktualisieren"){Task{await model.loadSpoolAppearance(force:true);initialized=false;choiceNote="";initializeChoice()}}}
            }.disabled(saving).overlay{if saving{ProgressView("Auswahl wird gespeichert …")}}.navigationTitle("Spulendesign")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving || model.appearanceMutationBusy)}}
        }.task{await model.loadSpoolAppearance(force:true);initializeChoice()}.onChange(of:model.spoolAppearance?.revision){_ in if !initialized{initializeChoice()}}.interactiveDismissDisabled(saving || model.appearanceMutationBusy)
    }
    private func initializeChoice(){
        guard !initialized,let s=spool,let state=model.spoolAppearance,let target=model.spoolDesignTarget(s) else{return}
        initialized=true;initialRevision=state.revision;initialTarget=target;selected=state.overrideProfile(target:target)?.profileID ?? ""
    }
}

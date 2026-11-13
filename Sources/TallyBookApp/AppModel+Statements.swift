import AppKit
import FinanceCore

extension AppModel {
    func exportStatement(id: String, environmentID: String) {
        guard activeEnvironment?.id == environmentID, let attachment=currentStore?.document.attachments.first(where:{$0.id==id}) else { error="Unlock the original environment to export this statement.";return }
        let panel=NSSavePanel()
        panel.title="Export retained statement"
        panel.message="This saves a readable copy outside Tally Book’s encrypted vault. Choose a private location."
        panel.nameFieldStringValue=URL(fileURLWithPath:attachment.fileName).lastPathComponent
        guard panel.runModal() == .OK, let url=panel.url else{return}
        guard activeEnvironment?.id == environmentID,currentStore?.document.attachments.contains(where:{$0.id==id}) == true else{error="The environment changed. Reopen the statement in its original environment.";return}
        do{try attachment.data.write(to:url,options:.atomic);try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path);notice="Statement exported as a readable copy."}catch{self.error=error.localizedDescription}
    }
}

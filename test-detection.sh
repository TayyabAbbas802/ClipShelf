#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
{
sed -n '1,/^struct LocalNote/{ /^struct LocalNote/d; p; }' NoteIndex.swift
cat <<'SWIFT'
final class Node {
    var role:String, id:String, label:String, children:[Node], rect:CGRect
    init(_ role:String,_ id:String="",_ label:String="",_ children:[Node]=[],_ top:Int=0,_ height:Int=600) {
        self.role = role; self.id = id; self.label = label; self.children = children
        rect = CGRect(x:0,y:top,width:500,height:height)
    }
}
enum AX {
    static func hit(_ app:Node,_ point:CGPoint) -> Node? { Node("AXMenu") }
    static func element(_ e:Node,_ key:String) -> Node? { nil }
    static func children(_ e:Node,_ key:String="AXChildren") -> [Node] { e.children }
    static func frame(_ e:Node) -> CGRect? { e.rect }
    static func string(_ e:Node,_ key:String) -> String {
        ["AXRole":e.role,"AXIdentifier":e.id,"AXDescription":e.label][key] ?? ""
    }
SWIFT
sed -n '/    static func voice(at point:/,/^    }$/p' WhatsAppMenu.swift | sed 's/AXUIElement/Node/g'
cat <<'SWIFT'
}
let samples = [(52,24),(23,26),(17,27)]
let rows = samples.enumerated().map { index,pair in
    Node("AXStaticText","WAMessageBubbleTableViewCell","‎Your voice message, ‎Duration: \(pair.0) seconds, 5:\(pair.1) PM, ‎Played.",[],90*index,84)
}
let chat = Node("AXGroup","ChatMessagesTableView","",rows)
let win = Node("AXWindow","","",[Node("AXSplitGroup","","",[Node("AXGroup","","",[chat])])])
let app = Node("AXApplication","","",[win])
for (i,sample) in samples.enumerated() {
    let hint = AX.voice(at:CGPoint(x:100,y:90*i+40),in:app)
    precondition(hint?.seconds == sample.0 && hint?.minute == 1020+sample.1)
}
precondition(AX.voice(at:CGPoint(x:120,y:86),in:app) == nil)
chat.children.append(rows[0])
precondition(AX.voice(at:CGPoint(x:120,y:30),in:app) == nil)
print("Covered voice rows, gaps and ambiguous frames passed")
SWIFT
} > .build/check-rows.swift
swift -module-cache-path .build/cache .build/check-rows.swift

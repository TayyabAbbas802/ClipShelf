import Foundation

enum RomanUrdu {
    // Chat spellings restore vowels that Urdu normally leaves unwritten.
    private static let words: [String:String] = {
        let list = """
        آپ aap اپ aap میں main مجھے mujhe مجھ mujh میرے mere میرا mera میری meri ہمیں humein ہم hum ہمارا hamara ہماری hamari ہمارے hamare تم tum تمہیں tumhein تمہارا tumhara تمہاری tumhari تمہارے tumhare تیرا tera تو to اس is اُس us اسے usay ان in انھیں unhein انہیں unhein وہ woh وو wo یہ ye یہاں yahan وہاں wahan اِس is
        کے ke کا ka کی ki کہ ke کو ko نے ne سے se پر par پہ pe پے pe تک tak لیے liye لئے liye ساتھ saath اور aur بھی bhi یا ya اندر andar باہر bahar بغیر baghair بعد baad پہلے pehle پھر phir لیکن lekin مگر magar اگر agar کیونکہ kyunke جب jab تب tab اب ab ابھی abhi بس bas ابھى abhi توہ toh سب sab کوئی koi کچھ kuch ایک aik دو do تین teen چار chaar پانچ paanch چھ chhe سات saat آٹھ aath نو nau دس das
        کیا kya کیوں kyun کب kab کہاں kahan کون kaun کیسے kaisay کیسا kaisa کیسی kaisi جیسے jaisay جیسا jaisa جیسی jaisi ویسے waisay ایسے aisay ایسا aisa کتنے kitne کتنا kitna کتنی kitni کدھر kidhar ادھر idhar جدھر jidhar جس jis جو jo جن jin کس kis کسے kisay کسطرح kistarah طرح tarah
        ہے hai ہیں hain ہوں hoon ہو ho تھا tha تھے thay تھی thi تھیں theen ہوںگے honge ہوگا hoga ہوگی hogi ہوتے hotay ہوتی hoti ہوتا hota گا ga گی gi گے ge ہوئیں huin ہوا hua ہوئے huay ہوئی hui گیا gaya گئی gayi گئے gaye رہا raha رہے rahay رہی rahi رہ reh کر kar کرو karo کریں karein کروا karwa کرتا karta کرتی karti کرتے kartay کرنا karna کرنی karni کرنے karne کرکے karke کرلیا karliya کرلیں karlein
        نہیں nahi نہ na نا na مت mat ہاں haan جی ji اچھا acha اچھی achi اچھے achay ٹھیک theek بالکل bilkul بہت bohat زیادہ zyada تھوڑا thora تھوڑی thori کم kam بھیج bhej بھیجنا bhejna بھیجو bhejo بھیجیں bhejein دینا dena دینہ dena دو do دوں doon دے de دیں dein دیا diya دی di دےدو dedo بتاؤ batao بتا bata بتایا bataya بتانا batana بتائیں batayein سمجھ samajh سمجھا samjha سکتا sakta سکتی sakti سکتے saktay چاہیے chahiye چاہئے chahiye چاہتا chahta چاہتی chahti چاہے chahay چاہیں chahein
        لو lo لے le لیا liya لینے lene لینا lena لیاہے liyahai آ aa آؤ aao آئیں aayein آیا aaya آئے aaye آنا aana آنے aane جا ja جاؤ jao جانا jana جائیں jayein جائے jaye جاتا jata آتا aata آتے aatay جان jaan چلو chalo چل chal مل mil ملتے miltay ملنا milna دیکھ dekh دیکھو dekho دیکھا dekha دیکھنا dekhna دیکھیں dekhein سن sun سنو suno سنا suna بول bol بولو bolo کہا kaha کہنا kehna کہہ keh لگ lag لگا laga لگتا lagta پڑے paray پاس paas رکھ rakh رکھا rakha ختم khatam تیار tayyar ضروری zaroori ضرور zaroor
        آج aaj کل kal پرسوں parson صبح subah شام shaam رات raat دن din دوپہر dopahar وقت waqt دیر dair منٹ minute گھنٹے ghantay بجے bajay بار baar سال saal ہفتے haftay گھر ghar بات baat باتیں baatein کام kaam حال haal نام naam نمبر number فون phone پیسے paisay سوال sawal جواب jawab مسئلہ masla چیز cheez دوست dost بھائی bhai یار yaar بندہ banda سر sir بتائیں batayein شکریہ shukriya مہربانی meherbani سلام salam السلام assalam علیکم alaikum وعلیکم walaikum اللہ Allah حافظ hafiz خدا khuda خیر khair انشاءاللہ InshaAllah الحمدللہ Alhamdulillah مبارک mubarak معاف maaf
        اردو Urdu ہندی Hindi انگلش English انگریزی English رومن Roman پاکستان Pakistan کراچی Karachi لاہور Lahore اسلام Islam آباد abad علی Ali احمد Ahmed محمد Muhammad حسن Hassan عمر Umar زیشان Zeeshan حیدر Haider
        میسج message میسجز messages میسیج message میسجس messages میسیجز messages پیغام paigham واٹس Whats ایپ app واٹسایپ WhatsApp واٹسپ WhatsApp آڈیو audio ویڈیو video وائس voice نوٹ note کال call فائل file لنک link سینڈ send ٹائم time میٹنگ meeting آفس office پلیز please سوری sorry اوکے okay اوکی okay چیک check ریکارڈ record ڈاؤن down لوڈ load کمپیوٹر computer اکاؤنٹ account پروجیکٹ project کلائنٹ client ای e میل mail ڈیٹا data سسٹم system کوڈ code کاپی copy ریپلائی reply اپڈیٹ update
        """
        let tokens = list.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        precondition(tokens.count.isMultiple(of:2))
        var result = [String:String]()
        for i in stride(from:0,to:tokens.count,by:2) { result[tokens[i]] = tokens[i+1] }
        return result
    }()
    private static let letters:[Character:String] = [
        "ا":"a","آ":"aa","ب":"b","پ":"p","ت":"t","ٹ":"t","ث":"s","ج":"j","چ":"ch","ح":"h","خ":"kh","د":"d","ڈ":"d","ذ":"z","ر":"r","ڑ":"r","ز":"z","ژ":"zh","س":"s","ش":"sh","ص":"s","ض":"z","ط":"t","ظ":"z","ع":"a","غ":"gh","ف":"f","ق":"q","ک":"k","گ":"g","ل":"l","م":"m","ن":"n","ں":"n","و":"o","ہ":"h","ھ":"h","ء":"","ی":"i","ے":"ay","ئ":"i","ؤ":"o","ۃ":"t","ۂ":"a","أ":"a","إ":"i"
    ]
    private static let marks:[Character:String] = ["؟":"?","،":",","۔":".","؛":";"]
    static func convert(_ text:String) -> String {
        var output = "", word = "", previous = ""
        func flush() {
            guard !word.isEmpty else { return }
            if word == "میں" && ["گھر","آفس","شام","بات","پیغام","میسج","اردو","دن","رات","پاکستان","اس","ان","جس","کام","وقت","زبان"].contains(previous) {
                output += "mein"
            } else if let spelling = words[word] { output += spelling }
            else {
                let chars = Array(word)
                for (i,c) in chars.enumerated() {
                    if c == "و" && i == 0 { output += "w" }
                    else if c == "ی" && i == 0 && chars.count > 1 { output += "y" }
                    else { output += letters[c] ?? String(c) }
                }
            }
            previous = word
            word = ""
        }
        for u in text.unicodeScalars {
            if (0x64B...0x65F).contains(u.value) || [0x670,0x640].contains(u.value) { continue }
            let c = Character(String(u))
            if (0x600...0x6ff).contains(u.value) && CharacterSet.letters.contains(u) {
                switch c {
                case "ك": word.append("ک")
                case "ي","ى": word.append("ی")
                case "ه": word.append("ہ")
                default: word.append(c)
                }
            } else {
                flush()
                if !CharacterSet.whitespaces.contains(u) { previous = "" }
                if (0x6f0...0x6f9).contains(u.value) || (0x660...0x669).contains(u.value) { output += String(u.value % 16) }
                else { output += marks[c] ?? String(c) }
            }
        }
        flush()
        return output
    }
}

import Testing
@testable import Assistant

struct HinglishTests {
    @Test("Hindi is shown the way people type it", arguments: [
        ("एक था जंगल, जिसमें एक छोटा सा खरगोश रहता था। एक दिन उसे एक जादुई गाजर मिली, जिसने उसका जीवन बदल दिया।",
         "Ek tha jungle, jisme ek chhota sa khargosh rehta tha. Ek din use ek jadui gajar mili, jisne uska jivan badal diya."),
        ("अगर मूड हल्का रखना है, तो कोई अच्छी कॉमेडी मूवी देख सकते हो!", "Agar mood halka rakhna hai, to koi achhi comedy movie dekh sakte ho!"),
        ("अरे वाह, मैं हिंदी भी बोलता हूँ।", "Are waah, main hindi bhi bolta hoon."),
        ("ठीक है, कल ५ बजे बात करते हैं। तुम्हारा नाम क्या है?", "Theek hai, kal 5 baje baat karte hain. Tumhara naam kya hai?"),
        ("नहीं यार, पहले लंबा ब्रेक लो। सब समझना ज़रूरी नहीं", "Nahi yaar, pehle lamba brek lo. Sab samajhna zaruri nahi"),
        ("लड़की ने किताब पढ़ी और दोस्त के लिए फूल लाई", "Ladki ne kitab padhi aur dost ke liye phool lai"),
        ("Plan ready है, meeting 5 बजे", "Plan ready hai, meeting 5 baje"),
        ("मोबाइल बालकनी में रखा है", "Mobile balcony mein rakha hai"),
    ])
    func writes(hindi: String, latin: String) { #expect(Hinglish.write(hindi) == latin) }

    @Test("Other text stays as it is") func leaves() { #expect(Hinglish.write("Café, 5 PM. ok") == "Café, 5 PM. ok") }
}

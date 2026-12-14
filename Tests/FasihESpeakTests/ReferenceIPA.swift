// The IPA a stock eSpeak NG 1.52.0 gives (en-us) through upstream Fasih 2.2's calls, with the data of upstream's
// espeakng_loader 0.2.4 wheel: Tools/espeak/reference.sh (ESPEAK_REFERENCE_DATA=<the wheel's espeak-ng-data>), one
// text per line ("\n" for a line break). For `enUS` the same in one run as with a run for each text.
enum ReferenceIPA {
    static let enUS: [(text: String, ipa: String)] = [
        ("Hello world.",
         "həlˈoʊ wˈɜːld"),
        ("The quick brown fox jumps over the lazy dog.",
         "ðə kwˈɪk bɹˈaʊn fˈɑːks dʒˈʌmps ˌoʊvɚ ðə lˈeɪzi dˈɑːɡ"),
        ("I have 3 apples and 21 oranges, costing $4.50 in 2024.",
         "aɪ hæv θɹˈiː ˈæpəlz ænd twˈɛnti wˈʌn ˈɔɹɪndʒᵻz kˈɔstɪŋ dˈɑːlɚ fˈɔːɹ pɔɪnt fˈaɪv zˈiəɹoʊ ɪn tˈuː θˈaʊzənd twˈɛnti fˈɔːɹ"),
        ("Dr. Smith lives at 221B Baker St., doesn't he?",
         "dˈɑːktɚ smˈɪθ lˈaɪvz æt tˈuːhˈʌndɹɪd twˈɛnti wˈʌn bˈiː bˈeɪkɚ sənt dˈʌzənt hiː"),
        ("",
         ""),
        ("Wait... what?! Yes; no: maybe.",
         "wˈeɪt wˌʌt jˈɛs nˈoʊ mˈeɪbiː"),
        ("e.g. NASA, the U.S.A. and Mr. O'Brien",
         "ˌiːdʒˈiː nˈæsɐ ðə jˌuːˌɛsˈeɪ ænd mˈɪstɚ oʊbɹˈaɪən"),
        ("Café naïve résumé — “quoted” text",
         "kæfˈeɪ naɪˈiːv ɹˈɛzuːmˌeɪ kwˈoʊɾᵻd tˈɛkst"),
        ("It's 3:45 pm on 12/25/2024; the 1st, 2nd and 3rd of 1,234,567 people paid 15% (or €20).",
         "ɪts θɹˈiː fˈɔːɹɾi fˈaɪv pˌiːˈɛm ˌɔn twˈɛlv slˈæʃ twˈɛnti fˈaɪv slˈæʃ tˈuː θˈaʊzənd twˈɛnti fˈɔːɹ ðə fˈɜːst sˈɛkənd ænd θˈɜːd ʌv wˈʌn mˈɪliən tˈuːhˈʌndɹɪd θˈɜːɾi fˈɔːɹ θˈaʊzənd fˈaɪvhˈʌndɹɪd sˈɪksti sˈɛvən pˈiːpəl pˈeɪd fˈɪftiːn pɚsˈɛnt ɔːɹ jˈʊɹɹoʊz twˈɛnti"),
        ("...",
         ""),
        (" ",
         ""),
        ("\"Hello,\" she said. \"Goodbye!\"",
         "həlˈoʊ ʃiː sˈɛd ɡʊdbˈaɪ"),
        ("Visit https://example.com or mail info@example.com today.",
         "vˈɪzɪt ˌeɪtʃtˌiːtˈiːpˌiːˈɛs kˈoʊlənslˌæʃslæʃ ɛɡzˈæmpəl dˈɑːt kˈɑːm ɔːɹ mˈeɪl ˈɪnfoʊ æt ɛɡzˈæmpəl dˈɑːt kˈɑːm tədˈeɪ"),
        ("The well-known self-driving car's GPS said: turn left in 0.5 miles.",
         "ðə wˈɛlnˈoʊn sˈɛlfdɹˈaɪvɪŋ kˈɑːɹz dʒˌiːpˌiːˈɛs sˈɛd tˈɜːn lˈɛft ɪn zˈiəɹoʊ pɔɪnt fˈaɪv mˈaɪlz"),
        ("I read the book yesterday, and I will read it again; I live here, but the live show was great.",
         "aɪ ɹˈiːd ðə bˈʊk jˈɛstɚdˌeɪ ænd aɪ wɪl ɹˈiːd ɪɾ ɐɡˈɛn aɪ lˈɪv hˈɪɹ bˌʌt ðə lˈaɪv ʃˈoʊ wʌz ɡɹˈeɪt"),
        ("Mr. and Mrs. Jones, Ph.D., vs. Smith & Co. Inc.",
         "mˈɪstɚɹ ænd mˈɪsɪz dʒˈoʊnz pˌiːˈeɪtʃ dˈɑːt dˈiː dˈɑːt vˌiːˈɛs smˈɪθ ænd kˈoʊ ˈɪŋk"),
        ("WWII ended in 1945 AD, Louis XIV reigned, chapter IV.",
         "dˌʌbəljˌuːdʌbəljuːtˈuː ˈɛndᵻd ɪn nˈaɪntiːnhˈʌndɹɪd fˈɔːɹɾi fˈaɪv ˌeɪdˈiː lˈuːi ɹˌoʊmən fˈɔːɹtiːn ɹˈeɪnd tʃˈæptɚ ɹˌoʊmən fˈɔːɹ"),
        ("😀 smile",
         "ɡɹˈɪnɪŋ fˈeɪs smˈaɪl"),
        ("First line\nsecond line\n\nA new paragraph.",
         "fˈɜːst lˈaɪn sˈɛkənd lˈaɪn ɐ nˈuː pˈæɹəɡɹˌæf"),
        ("Numbers: 0, 7, 13, 100, 1000000, -42, 3.14159, 1/2, 2nd, 10th, 101st.",
         "nˈʌmbɚz zˈiəɹoʊ sˈɛvən θˈɜːtiːn wˈʌnhˈʌndɹɪd wˈʌn mˈɪliən mˈaɪnəs fˈɔːɹɾi tˈuː θɹˈiː pɔɪnt wˈʌn fˈɔːɹ wˈʌn fˈaɪv nˈaɪn wˈʌn slˈæʃ tˈuː sˈɛkənd tˈɛnθ wˈʌnhˈʌndɹɪd fˈɜːst"),
        ("Ångström, façade, jalapeño, über, smörgåsbord, coöperate, Straße",
         "ˈæŋstɹɜːm fəsˈɑːd dʒˌælɐpˈiːnjoʊ ˈuːbɚ smˈɜːɡɐsbˌɔːɹd kˈɑːɚpɚɹˌeɪt stɹˈeɪs"),
        ("Non\u{00A0}breaking space and tab\tseparated words",
         "nˈɑːn bɹˈeɪkɪŋ spˈeɪs ænd tˈæb sˈɛpɚɹˌeɪɾᵻd wˈɜːdz"),
        ("UPPER CASE TEXT and MiXeD cAsE and iPhone and macOS",
         "ˌʌpɚ kˈeɪs tˈɛkst ænd mˈaɪ zˈiː dˈiː sˈiː æz ˈiː ænd ˈaɪ fˈoʊn ænd mˈæk ˌoʊˈɛs"),
        ("£5, ¥100, ½ cup, 2² and 10°C",
         "pˈaʊnd fˈaɪv jˈɛn wˈʌnhˈʌndɹɪd ɐ hˈæf kˈʌp tˈuː tˈuː ænd tˈɛn dᵻɡɹˈiːz sˈiː"),
        ("Hmm. Uh-huh! Oh, okay?",
         "həm ˈʌhˈʌ ˈoʊ oʊkˈeɪ"),
        ("In the beginning of the twentieth century, the small town of Millbrook had only 2,450 residents, three churches and a single school. By 1955, after the railway arrived, its population had grown to nearly 18,000; new factories made furniture and textiles. Today, visitors come for the autumn festival, the restored Victorian theatre on Main St., and the trails that wind through the green hills around it, all year.",
         "ɪnðə bɪɡˈɪnɪŋ ʌvðə twˈɛntiəθ sˈɛntʃɚɹi ðə smˈɔːl tˈaʊn ʌv mˈɪlbɹʊk hæd ˈoʊnli tˈuː θˈaʊzənd fˈɔːɹhˈʌndɹɪd fˈɪfti ɹˈɛzᵻdənts θɹˈiː tʃˈɜːtʃᵻz ænd ɐ sˈɪŋɡəl skˈuːl baɪ nˈaɪntiːnhˈʌndɹɪd fˈɪfti fˈaɪv ˈæftɚ ðə ɹˈeɪlweɪ ɚɹˈaɪvd ɪts pˌɑːpjʊlˈeɪʃən hæd ɡɹˈoʊn tə nˌɪɹli ˈeɪtiːn θˈaʊzənd nˈuː fˈæktɚɹiz mˌeɪd fˈɜːnɪtʃɚ ænd tˈɛkstaɪlz tədˈeɪ vˈɪzɪɾɚz kˈʌm fɚðɪ ˈɔːɾʌm fˈɛstɪvəl ðə ɹᵻstˈɔːɹd vɪktˈɔːɹiən θˈiəɾɚɹ ˌɔn mˈeɪnstɹˌiːt ænd ðə tɹˈeɪlz ðæt wˈɪnd θɹuː ðə ɡɹˈiːn hˈɪlz ɚɹˈaʊnd ɪt ˈɔːl jˈɪɹ"),
    ]

    /// 414 characters: the speed test's text, the last of `enUS`.
    static var paragraph: (text: String, ipa: String) { enUS[enUS.count - 1] }

    /// Texts whose IPA a stock eSpeak NG changes when it read `previous` just before (a character it read ahead at the
    /// end of `previous` begins `text`): `ipa` is the stock eSpeak NG's for `text` alone (reference.sh in a run of its
    /// own), and `previousIPA` for `previous` alone. The last two pairs came from 400 random texts.
    static let afterOtherTexts: [(previous: String, previousIPA: String, text: String, ipa: String)] = [
        ("\"Hello,\" she said. \"Goodbye!\"", "həlˈoʊ ʃiː sˈɛd ɡʊdbˈaɪ",
         "Mr. and Mrs. Jones, Ph.D., vs. Smith & Co. Inc.",
         "mˈɪstɚɹ ænd mˈɪsɪz dʒˈoʊnz pˌiːˈeɪtʃ dˈɑːt dˈiː dˈɑːt vˌiːˈɛs smˈɪθ ænd kˈoʊ ˈɪŋk"),
        ("\"Hello,\" she said. \"Goodbye!\"", "həlˈoʊ ʃiː sˈɛd ɡʊdbˈaɪ",
         "😀 smile", "ɡɹˈɪnɪŋ fˈeɪs smˈaɪl"),
        ("Long… St..", "lˈɔŋ sənt",
         "$20 called not \"double\". where at her but.",
         "dˈɑːlɚ twˈɛnti kˈɔːld nˌɑːt dˈʌbəl dˈɑːt wˈɛɹ æt hɜː bˌʌt"),
        ("P.m. Mrs. take etc. other if 2024 would your me read our when FBI made his... ½",
         "pˌiːˈɛm mˈɪsɪz tˈeɪk ɛtsˈɛtɹə ˈʌðɚ ɪf tˈuː θˈaʊzənd twˈɛnti fˈɔːɹ wʊd jʊɹ mˌiː ɹˈiːd ˌaʊɚ wɛn ˌɛfbˌiːˈaɪ mˌeɪd hˈɪz",
         "\"Their iOS; read) your – €5 came what!", "ðɛɹ ˈaɪ ˌoʊˈɛs ɹˈiːd jʊɹ jˈʊɹɹoʊz fˈaɪv kˈeɪm wˈʌt"),
    ]
}

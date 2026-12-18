// Made by Tools/phonon/make_catalog.py from the Core ML bundles and their release assets: do not edit.
import Foundation

extension PhononCatalog {
    /// The models of the `phonon-voices` release, the Arabic one first.
    public static let models: [PhononCatalogModel] = [
        PhononCatalogModel(
            key: "ar", bundleName: "phonon-40m-ar-coreml",
            languages: ["ar"],
            voices: ["Bilal", "Ammar", "Suhaib", "Asma", "Zainab", "Tala"],
            size: 101_714_820, sha256: "1782f3d25d1b3982c8a0d994fbb909bfa38d3935b102a387511aae0ac14fed29",
            bundleSHA256: "c05f25b8f6361742203c5aefb3add309898e32a9ed7895e174ea25e7cbf9a46c",
            built: 1797616044, unpackedSize: 126_752_145, installedSize: 129_153_360),
        PhononCatalogModel(
            key: "base", bundleName: "phonon-40m-multilingual-coreml",
            languages: ["en", "fr", "de", "pt", "es"],
            voices: [
                "Alba", "Aldo", "Alfie", "Alicia", "Annika", "Anton", "Arnaud", "Augustin", "Azgorath", "Azucena",
                "Baptiste", "Borja", "Brooklyn", "Bryony", "Candela", "Captain Silas Blackwater", "Celia", "Clarice",
                "Coralie", "Danae", "Davi", "Delia", "Débora", "Easton", "Edwin", "Elodie-Rose", "Everly",
                "Fairy Godmother", "Fennick the Young Elf", "Flávia", "Freya", "Grub the Ogre", "Guillermo",
                "Hadley", "Harper", "Henrik", "Hugh", "Hélène", "Igor", "Iker", "Imogen", "Isadora", "Izan", "Jette",
                "Jimena", "Josefine", "Jule", "Jules", "Juniper", "Kauã", "Lalo", "Leon", "Leonel", "Lilou", "Lotta",
                "Lottie", "Lucien", "Lucía-Sol", "Maeve", "Manuela-Lu", "Marcelo", "Marcos", "Marius", "Marlowe",
                "Master Aldric", "Mats", "Maëlys", "Micah", "Mika", "Miles", "Mirko", "Morwenna of the Deep", "Nele",
                "Nerea", "Nico", "Ninon", "Noa", "Noémie", "Nuno", "Old Mortlake", "Orianne", "Otávio", "Pippa",
                "Preston", "Rafaela", "Rebeca", "Regina", "Reuben", "Russell", "Sir Bramwell", "Solène", "Spencer",
                "Sterling", "Svea", "Teddy", "The Snow Queen", "The Thing Under the Stairs", "Tilly", "Tiphaine",
                "Toby", "Trevor", "Ulises", "Vitor", "Vyrmathrax the Ancient", "Ximena", "Yael", "Zoey",
            ],
            size: 125_560_978, sha256: "9fd36daa692ccbcdd3d198edb8869475dc5c0afbeb78bd8f2e86c6f1498bf612",
            bundleSHA256: "993e6fa774dc8de95e53ebc233e49e52e76c971637029b06274eca904afed94e",
            built: 1797617757, unpackedSize: 152_631_271, installedSize: 155_032_486),
        PhononCatalogModel(
            key: "fi", bundleName: "phonon-40m-fi-coreml",
            languages: ["fi"],
            voices: ["Aino", "Emmi", "Juha", "Petri", "Sami"],
            size: 101_447_868, sha256: "599d9fd6b038536a2e74c74dbf1d65f3b408dd15cf7f5bb20b59b66b6ba051bb",
            bundleSHA256: "15abab38098802ab5b7595f7b2561220d80d836c3e07ebc4c1a4532625600323",
            built: 1797617743, unpackedSize: 126_489_479, installedSize: 128_890_694),
        PhononCatalogModel(
            key: "hi", bundleName: "phonon-40m-hi-coreml",
            languages: ["hi"],
            voices: ["Aditya", "Neha", "Priya", "Rahul", "Shreya", "Siddharth"],
            size: 101_700_749, sha256: "73409272c3c5b25521ab26e413d1ecc7936b88bf5c6cf7d7c1f87c4729c17536",
            bundleSHA256: "e02f7e8fa306c594dd4ca518be66f01939e9382c73ebda2ea3536d2d72f60549",
            built: 1797617744, unpackedSize: 126_762_046, installedSize: 129_163_261),
        PhononCatalogModel(
            key: "it", bundleName: "phonon-40m-it-coreml",
            languages: ["it"],
            voices: ["Corrado", "Francesca", "Giulia", "Luca", "Martina", "Matteo"],
            size: 101_398_183, sha256: "cd6a9126f04ccd3476a493c0923b0044f9c7d39051e9513fc2ccd6cf05754dc6",
            bundleSHA256: "185e4b1c8ede731a3436fff893e37693b51b5b9f5c8ce68448e81e801509dff8",
            built: 1797617746, unpackedSize: 126_745_291, installedSize: 129_146_506),
        PhononCatalogModel(
            key: "ja", bundleName: "phonon-40m-ja-coreml",
            languages: ["ja"],
            voices: ["Haruka", "Haruto", "Kenji", "Rina", "Takumi", "Yui"],
            size: 101_708_764, sha256: "e9382247e048449e62993a8588266982193e70e75e3d64d56439603e2b5d6103",
            bundleSHA256: "336b8ac41c710d572192c6df964c6db0793730c51c5eeb7e21d699ed692d2ef7",
            built: 1797617748, unpackedSize: 126_741_125, installedSize: 129_142_340),
        PhononCatalogModel(
            key: "ko", bundleName: "phonon-40m-ko-coreml",
            languages: ["ko"],
            voices: ["Hyesun", "Hyunwoo", "Jinwoo", "Kyungmin", "Mijin", "Yerin"],
            size: 101_700_844, sha256: "e6b8508790f794d70156c7feb6218d152bee296ac9c98db26e573bff33c59e0b",
            bundleSHA256: "52cbd8937ad80132aa1688e907ba9b2e0c737484b18e9c0180b7d7935c00d0c5",
            built: 1797617749, unpackedSize: 126_743_589, installedSize: 129_144_804),
        PhononCatalogModel(
            key: "nl", bundleName: "phonon-40m-nl-coreml",
            languages: ["nl"],
            voices: ["Annemiek", "Eva", "Ingrid", "Maarten", "Rutger", "Thijs"],
            size: 101_673_353, sha256: "2f54db801f5b21d23a467319b617b6d022a8e39a7ea13cd106af9432cbe49068",
            bundleSHA256: "7366ae7fa52626df14bea77dcc62fa12042a251f65efeade6760c59e686a08fb",
            built: 1797617751, unpackedSize: 126_744_861, installedSize: 129_146_076),
        PhononCatalogModel(
            key: "no", bundleName: "phonon-40m-no-coreml",
            languages: ["no"],
            voices: ["Eirik", "Hanne", "Kjetil", "Marte", "Morten"],
            size: 101_441_506, sha256: "0d69ca31bccdf6ef2cf9757adccc8a63792b245cbd3ea315a37bf90d4a37d4b2",
            bundleSHA256: "6405bb136b20ce0f4098a582f1feaa18a6df41a0f05b531499f2735ed5a7c1b5",
            built: 1797617752, unpackedSize: 126_488_876, installedSize: 128_890_091),
        PhononCatalogModel(
            key: "pl", bundleName: "phonon-40m-pl-coreml",
            languages: ["pl"],
            voices: ["Karolina", "Marta", "Michał", "Natalia", "Paweł", "Łukasz"],
            size: 101_692_289, sha256: "6ea8c82245603ce441583c41886d4c9dd835afc780b3741914e433dde26ab7fc",
            bundleSHA256: "592aa09a6b9c69f4af49ad288b6e1158c73dcb6afbaf687d6c4eeb89b035d342",
            built: 1797617754, unpackedSize: 126_745_741, installedSize: 129_146_956),
        PhononCatalogModel(
            key: "sv", bundleName: "phonon-40m-sv-coreml",
            languages: ["sv"],
            voices: ["Fredrik", "Gustav", "Lovisa", "Maja", "Mattias", "Saga"],
            size: 101_688_847, sha256: "dd69fa4313207d5c1adf7b025df66b2b310d17ba5720150ef2ca11cf565ec5df",
            bundleSHA256: "a86e99104ad768b197c7cf577d3d08982fd317e66aa1eb2bccb5ebb609f97873",
            built: 1797617756, unpackedSize: 126_745_315, installedSize: 129_146_530),
    ]

    /// Gradium's voice catalogue (voices.jsonl of gradium/phonon-voices) for the voices of these models: each voice's
    /// name, language, locale and gender (none for its character voices), as `PhononStore.details(fromCatalog:)` reads it.
    public static let voiceCatalogue = #"""
{"name":"Zoey","language":"en","locale":"en-us","gender":"female"}
{"name":"Juniper","language":"en","locale":"en-us","gender":"female"}
{"name":"Everly","language":"en","locale":"en-us","gender":"female"}
{"name":"Harper","language":"en","locale":"en-us","gender":"female"}
{"name":"Hadley","language":"en","locale":"en-us","gender":"female"}
{"name":"Delia","language":"en","locale":"en-us","gender":"female"}
{"name":"Easton","language":"en","locale":"en-us","gender":"male"}
{"name":"Micah","language":"en","locale":"en-us","gender":"male"}
{"name":"Trevor","language":"en","locale":"en-us","gender":"male"}
{"name":"Russell","language":"en","locale":"en-us","gender":"male"}
{"name":"Preston","language":"en","locale":"en-us","gender":"male"}
{"name":"Miles","language":"en","locale":"en-us","gender":"male"}
{"name":"Sterling","language":"en","locale":"en-us","gender":"male"}
{"name":"Marlowe","language":"en","locale":"en-us","gender":"female"}
{"name":"Brooklyn","language":"en","locale":"en-us","gender":"female"}
{"name":"Maeve","language":"en","locale":"en-gb","gender":"female"}
{"name":"Freya","language":"en","locale":"en-gb","gender":"female"}
{"name":"Pippa","language":"en","locale":"en-gb","gender":"female"}
{"name":"Elodie-Rose","language":"en","locale":"en-gb","gender":"female"}
{"name":"Imogen","language":"en","locale":"en-gb","gender":"female"}
{"name":"Lottie","language":"en","locale":"en-gb","gender":"female"}
{"name":"Alfie","language":"en","locale":"en-gb","gender":"male"}
{"name":"Hugh","language":"en","locale":"en-gb","gender":"male"}
{"name":"Edwin","language":"en","locale":"en-gb","gender":"male"}
{"name":"Spencer","language":"en","locale":"en-gb","gender":"male"}
{"name":"Toby","language":"en","locale":"en-gb","gender":"male"}
{"name":"Teddy","language":"en","locale":"en-gb","gender":"male"}
{"name":"Noa","language":"es","locale":"es-es","gender":"female"}
{"name":"Lucía-Sol","language":"es","locale":"es-es","gender":"female"}
{"name":"Candela","language":"es","locale":"es-es","gender":"female"}
{"name":"Celia","language":"es","locale":"es-es","gender":"female"}
{"name":"Alba","language":"es","locale":"es-es","gender":"female"}
{"name":"Alicia","language":"es","locale":"es-es","gender":"female"}
{"name":"Marcos","language":"es","locale":"es-es","gender":"male"}
{"name":"Borja","language":"es","locale":"es-es","gender":"male"}
{"name":"Iker","language":"es","locale":"es-es","gender":"male"}
{"name":"Nuno","language":"es","locale":"es-es","gender":"male"}
{"name":"Izan","language":"es","locale":"es-es","gender":"male"}
{"name":"Guillermo","language":"es","locale":"es-es","gender":"male"}
{"name":"Rebeca","language":"es","locale":"es-mx","gender":"female"}
{"name":"Regina","language":"es","locale":"es-mx","gender":"female"}
{"name":"Danae","language":"es","locale":"es-mx","gender":"female"}
{"name":"Azucena","language":"es","locale":"es-mx","gender":"female"}
{"name":"Jimena","language":"es","locale":"es-mx","gender":"female"}
{"name":"Ximena","language":"es","locale":"es-mx","gender":"female"}
{"name":"Lalo","language":"es","locale":"es-mx","gender":"male"}
{"name":"Aldo","language":"es","locale":"es-mx","gender":"male"}
{"name":"Yael","language":"es","locale":"es-mx","gender":"male"}
{"name":"Ulises","language":"es","locale":"es-mx","gender":"male"}
{"name":"Leonel","language":"es","locale":"es-mx","gender":"male"}
{"name":"Nico","language":"es","locale":"es-mx","gender":"male"}
{"name":"Nele","language":"de","locale":"de-de","gender":"female"}
{"name":"Jette","language":"de","locale":"de-de","gender":"female"}
{"name":"Annika","language":"de","locale":"de-de","gender":"female"}
{"name":"Jule","language":"de","locale":"de-de","gender":"female"}
{"name":"Lotta","language":"de","locale":"de-de","gender":"female"}
{"name":"Josefine","language":"de","locale":"de-de","gender":"female"}
{"name":"Anton","language":"de","locale":"de-de","gender":"male"}
{"name":"Mirko","language":"de","locale":"de-de","gender":"male"}
{"name":"Mats","language":"de","locale":"de-de","gender":"male"}
{"name":"Henrik","language":"de","locale":"de-de","gender":"male"}
{"name":"Leon","language":"de","locale":"de-de","gender":"male"}
{"name":"Mika","language":"de","locale":"de-de","gender":"male"}
{"name":"Noémie","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Coralie","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Tiphaine","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Maëlys","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Orianne","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Solène","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Augustin","language":"fr","locale":"fr-fr","gender":"male"}
{"name":"Arnaud","language":"fr","locale":"fr-fr","gender":"male"}
{"name":"Jules","language":"fr","locale":"fr-fr","gender":"male"}
{"name":"Baptiste","language":"fr","locale":"fr-fr","gender":"male"}
{"name":"Lucien","language":"fr","locale":"fr-fr","gender":"male"}
{"name":"Marius","language":"fr","locale":"fr-fr","gender":"male"}
{"name":"Manuela-Lu","language":"pt","locale":"pt-br","gender":"female"}
{"name":"Isadora","language":"pt","locale":"pt-br","gender":"female"}
{"name":"Débora","language":"pt","locale":"pt-br","gender":"female"}
{"name":"Rafaela","language":"pt","locale":"pt-br","gender":"female"}
{"name":"Clarice","language":"pt","locale":"pt-br","gender":"female"}
{"name":"Flávia","language":"pt","locale":"pt-br","gender":"female"}
{"name":"Davi","language":"pt","locale":"pt-br","gender":"male"}
{"name":"Igor","language":"pt","locale":"pt-br","gender":"male"}
{"name":"Kauã","language":"pt","locale":"pt-br","gender":"male"}
{"name":"Vitor","language":"pt","locale":"pt-br","gender":"male"}
{"name":"Otávio","language":"pt","locale":"pt-br","gender":"male"}
{"name":"Marcelo","language":"pt","locale":"pt-br","gender":"male"}
{"name":"Bryony","language":"en","locale":"en-gb","gender":"female"}
{"name":"Reuben","language":"en","locale":"en-gb","gender":"male"}
{"name":"Tilly","language":"en","locale":"en-gb","gender":"female"}
{"name":"Ninon","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Nerea","language":"es","locale":"es-es","gender":"female"}
{"name":"Svea","language":"de","locale":"de-de","gender":"female"}
{"name":"Lilou","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Hélène","language":"fr","locale":"fr-fr","gender":"female"}
{"name":"Captain Silas Blackwater","language":"en","locale":"characters"}
{"name":"Morwenna of the Deep","language":"en","locale":"characters"}
{"name":"Old Mortlake","language":"en","locale":"characters"}
{"name":"Azgorath","language":"en","locale":"characters"}
{"name":"Fennick the Young Elf","language":"en","locale":"characters"}
{"name":"The Thing Under the Stairs","language":"en","locale":"characters"}
{"name":"Vyrmathrax the Ancient","language":"en","locale":"characters"}
{"name":"Grub the Ogre","language":"en","locale":"characters"}
{"name":"Master Aldric","language":"en","locale":"characters"}
{"name":"The Snow Queen","language":"en","locale":"characters"}
{"name":"Sir Bramwell","language":"en","locale":"characters"}
{"name":"Fairy Godmother","language":"en","locale":"characters"}
{"name":"Giulia","language":"it","locale":"it-it","gender":"female"}
{"name":"Martina","language":"it","locale":"it-it","gender":"female"}
{"name":"Francesca","language":"it","locale":"it-it","gender":"female"}
{"name":"Luca","language":"it","locale":"it-it","gender":"male"}
{"name":"Matteo","language":"it","locale":"it-it","gender":"male"}
{"name":"Corrado","language":"it","locale":"it-it","gender":"male"}
{"name":"Asma","language":"ar","locale":"ar","gender":"female"}
{"name":"Zainab","language":"ar","locale":"ar","gender":"female"}
{"name":"Tala","language":"ar","locale":"ar","gender":"female"}
{"name":"Ammar","language":"ar","locale":"ar","gender":"male"}
{"name":"Bilal","language":"ar","locale":"ar","gender":"male"}
{"name":"Suhaib","language":"ar","locale":"ar","gender":"male"}
{"name":"Neha","language":"hi","locale":"hi-in","gender":"female"}
{"name":"Priya","language":"hi","locale":"hi-in","gender":"female"}
{"name":"Shreya","language":"hi","locale":"hi-in","gender":"female"}
{"name":"Siddharth","language":"hi","locale":"hi-in","gender":"male"}
{"name":"Aditya","language":"hi","locale":"hi-in","gender":"male"}
{"name":"Rahul","language":"hi","locale":"hi-in","gender":"male"}
{"name":"Mattias","language":"sv","locale":"sv-se","gender":"male"}
{"name":"Gustav","language":"sv","locale":"sv-se","gender":"male"}
{"name":"Fredrik","language":"sv","locale":"sv-se","gender":"male"}
{"name":"Yerin","language":"ko","locale":"ko-kr","gender":"female"}
{"name":"Mijin","language":"ko","locale":"ko-kr","gender":"female"}
{"name":"Hyesun","language":"ko","locale":"ko-kr","gender":"female"}
{"name":"Hyunwoo","language":"ko","locale":"ko-kr","gender":"male"}
{"name":"Jinwoo","language":"ko","locale":"ko-kr","gender":"male"}
{"name":"Kyungmin","language":"ko","locale":"ko-kr","gender":"male"}
{"name":"Karolina","language":"pl","locale":"pl-pl","gender":"female"}
{"name":"Marta","language":"pl","locale":"pl-pl","gender":"female"}
{"name":"Natalia","language":"pl","locale":"pl-pl","gender":"female"}
{"name":"Paweł","language":"pl","locale":"pl-pl","gender":"male"}
{"name":"Łukasz","language":"pl","locale":"pl-pl","gender":"male"}
{"name":"Michał","language":"pl","locale":"pl-pl","gender":"male"}
{"name":"Ingrid","language":"nl","locale":"nl-nl","gender":"female"}
{"name":"Eva","language":"nl","locale":"nl-nl","gender":"female"}
{"name":"Annemiek","language":"nl","locale":"nl-nl","gender":"female"}
{"name":"Thijs","language":"nl","locale":"nl-nl","gender":"male"}
{"name":"Rutger","language":"nl","locale":"nl-nl","gender":"male"}
{"name":"Maarten","language":"nl","locale":"nl-nl","gender":"male"}
{"name":"Lovisa","language":"sv","locale":"sv-se","gender":"female"}
{"name":"Maja","language":"sv","locale":"sv-se","gender":"female"}
{"name":"Saga","language":"sv","locale":"sv-se","gender":"female"}
{"name":"Emmi","language":"fi","locale":"fi-fi","gender":"female"}
{"name":"Aino","language":"fi","locale":"fi-fi","gender":"female"}
{"name":"Sami","language":"fi","locale":"fi-fi","gender":"male"}
{"name":"Petri","language":"fi","locale":"fi-fi","gender":"male"}
{"name":"Juha","language":"fi","locale":"fi-fi","gender":"male"}
{"name":"Hanne","language":"no","locale":"no-no","gender":"female"}
{"name":"Marte","language":"no","locale":"no-no","gender":"female"}
{"name":"Eirik","language":"no","locale":"no-no","gender":"male"}
{"name":"Morten","language":"no","locale":"no-no","gender":"male"}
{"name":"Kjetil","language":"no","locale":"no-no","gender":"male"}
{"name":"Yui","language":"ja","locale":"ja-jp","gender":"female"}
{"name":"Rina","language":"ja","locale":"ja-jp","gender":"female"}
{"name":"Haruka","language":"ja","locale":"ja-jp","gender":"female"}
{"name":"Kenji","language":"ja","locale":"ja-jp","gender":"male"}
{"name":"Takumi","language":"ja","locale":"ja-jp","gender":"male"}
{"name":"Haruto","language":"ja","locale":"ja-jp","gender":"male"}
"""#
}

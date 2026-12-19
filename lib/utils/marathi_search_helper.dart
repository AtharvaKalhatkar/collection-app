class MarathiSearchHelper {
  static Map<String, String> _explicitDisplayNames = {};
  static Map<String, String> _reverseExplicitDisplayNames = {};

  static String normalizeDisplayNameKey(String text) => text
      .replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');

  static void setExplicitDisplayNames(Map<String, String> names) {
    final forward = <String, String>{};
    final reverse = <String, String>{};
    for (final entry in names.entries) {
      final rawSource = entry.key
          .replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '')
          .trim()
          .replaceAll(RegExp(r'\s+'), ' ');
      final key = normalizeDisplayNameKey(rawSource);
      final value = entry.value.trim();
      if (key.isEmpty || value.isEmpty) continue;
      forward[key] = value;
      if (hasDevanagari(rawSource) && !hasDevanagari(value)) {
        reverse.putIfAbsent(normalizeDisplayNameKey(value), () => rawSource);
      }
    }
    _explicitDisplayNames = forward;
    _reverseExplicitDisplayNames = reverse;
  }

  static String toProperEnglishName(String text) =>
      _explicitDisplayNames[normalizeDisplayNameKey(text)] ?? text;

  static String toMarathiDisplay(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || hasDevanagari(trimmed)) return text;
    return _reverseExplicitDisplayNames[normalizeDisplayNameKey(trimmed)] ??
        text;
  }

  // Dictionary mapping of Marathi words/roots to common English spellings for fuzzy search.
  static const Map<String, List<String>> _dictionary = {
    // Business keywords
    'जनरल': ['general', 'genral', 'gnrl'],
    'स्टोअर्स': ['stores', 'store', 'stors', 'stor'],
    'स्टोअर': ['store', 'stores'],
    'स्टोर्स': ['stores', 'store'],
    'स्टोर': ['store', 'stores'],
    'प्रोव्हिजन': ['provision', 'provisn', 'provison', 'provishen'],
    'प्रोव्हिजन्स': ['provisions', 'provision'],
    'प्रोव्हीजन': ['provision', 'provisions'],
    'प्रोविजन': ['provision', 'provisions'],
    'सुपर': ['super', 'supr'],
    'मार्केट': ['market', 'mrkt'],
    'सुपरमार्केट': ['supermarket', 'super market'],
    'ट्रेडर्स': ['traders', 'trader', 'trdr', 'tredars'],
    'ट्रेडर': ['trader', 'traders'],
    'ट्रेडिंग': ['trading', 'treding'],
    'एंटरप्रायजेस': ['enterprises', 'enterprise', 'entrprs'],
    'एंटप्रायजेस': ['enterprises', 'enterprise'],
    'एंटरप्रायझेस': ['enterprises', 'enterprise'],
    'एंटरप्राइजेस': ['enterprises', 'enterprise'],
    'एजन्सी': ['agency', 'ajency'],
    'एजन्सीज': ['agencies', 'agency'],
    'डिस्ट्रीब्युटर्स': ['distributors', 'distributor'],
    'डिस्ट्रिब्युटर्स': ['distributors', 'distributor'],
    'कंपनी': ['company', 'cmpny', 'co'],
    'शॉपी': ['shopee', 'shoppee', 'shopy', 'shoppy', 'shopi'],
    'शॉप': ['shop', 'shops'],
    'किराणा': ['kirana', 'kirna'],
    'किराना': ['kirana', 'kirna'],
    'किरणा': ['kirana', 'kirna'],
    'माल': ['maal', 'mal'],
    'व्हरायटी': ['variety', 'verayti'],
    'मार्ट': ['mart'],
    'मॉल': ['mall'],
    'बझार': ['bazar', 'bazaar'],
    'बाजार': ['bazar', 'bazaar'],
    'डेअरी': ['dairy', 'dery'],
    'दुध': ['dudh', 'doodh', 'milk'],
    'दूध': ['dudh', 'doodh', 'milk'],
    'स्मार्ट': ['smart'],
    'नॅशनल': ['national', 'nashnal'],
    'न्यू': ['new', 'nyu'],
    'हॉटेल': ['hotel'],
    'मेडिकल': ['medical', 'medikal'],
    'मेडिकल्स': ['medicals', 'medical'],
    'फार्मसी': ['pharmacy', 'farmacy'],
    'बेकरी': ['bakery', 'bekari'],
    'स्वीट्स': ['sweets', 'sweet'],
    'स्विट्स': ['sweets', 'sweet'],
    'फरसाण': ['farsan'],
    'नमकीन': ['namkeen'],
    'कलेक्शन': ['collection'],
    'सेंटर': ['center', 'centre'],
    'कॉर्नर': ['corner'],
    'केंद्र': ['kendra'],
    'भांडार': ['bhandar'],
    'भंडार': ['bhandar'],
    'सेवा': ['seva'],
    'संसार': ['sansar'],
    'सुविधा': ['suvidha'],
    'होलसेल': ['wholesale'],
    'दुकान': ['dukan', 'shop'],

    // Proper names & deities commonly used in Marathi shop names
    'श्री': ['shree', 'shri', 'sree', 'sri'],
    'साई': ['sai', 'sayi'],
    'साईकृपा': ['saikrupa', 'sai krupa'],
    'साईराम': ['sairam', 'sai ram'],
    'साईनाथ': ['sainath'],
    'ओम': ['om', 'aum'],
    'ओंकार': ['omkar', 'onkar'],
    'ओमकार': ['omkar'],
    'विशाल': ['vishal', 'wishal'],
    'प्रकाश': ['prakash', 'prkash'],
    'हनुमान': ['hanuman', 'maruti'],
    'मारुती': ['maruti', 'hanuman'],
    'साहिल': ['sahil'],
    'सहारा': ['sahara'],
    'संगम': ['sangam'],
    'श्रुती': ['shruti', 'sruti'],
    'रामदेव': ['ramdev', 'ramdeo'],
    'राम': ['ram', 'shriram'],
    'राजेश्वर': ['rajeshwar'],
    'युवराज': ['yuvraj'],
    'यश': ['yash'],
    'वाघजाई': ['vaghjai', 'waghjai', 'waghai'],
    'माता': ['mata'],
    'माऊली': ['mauli', 'mowli', 'mouli'],
    'माउली': ['mauli', 'mouli'],
    'कृपा': ['krupa', 'kripa'],
    'महादेव': ['mahadev'],
    'भाग्यलक्ष्मी': ['bhagyalaxmi', 'bhagyalakshmi'],
    'महालक्ष्मी': ['mahalaxmi', 'mahalakshmi'],
    'लक्ष्मी': ['laxmi', 'lakshmi'],
    'भवानी': ['bhavani', 'bhawani'],
    'बालाजी': ['balaji'],
    'पुरबजी': ['purabji', 'purbaji'],
    'निखिल': ['nikhil'],
    'नागेश्वर': ['nageshwar'],
    'तुळजाभवानी': ['tuljabhavani', 'tulja'],
    'तुळजाई': ['tuljai'],
    'तुळजा': ['tulja'],
    'तुलसी': ['tulsi'],
    'जय': ['jay', 'jai'],
    'मल्लिनाथजी': ['mallinathji', 'malinathji'],
    'छत्रपती': ['chhatrapati', 'chatrapati', 'shivaji'],
    'संभाजी': ['sambhaji', 'sanbhaji'],
    'शिवशंभो': ['shivshambho', 'shiv shambho'],
    'शिवाजी': ['shivaji'],
    'चौधरी': ['chaudhary', 'choudhary', 'choudhari', 'chaudhari'],
    'कृष्णकला': ['krishnakala'],
    'कृष्णा': ['krishna'],
    'काव्या': ['kavya'],
    'आर्यन': ['aryan'],
    'आई': ['aai', 'ai'],
    'अरिहंत': ['arihant'],
    'सतीश': ['satish', 'sateesh'],
    'गणेश': ['ganesh', 'ganpati'],
    'मल्हार': ['malhar', 'khandoba'],
    'राहुल': ['rahul'],
    'तुषार': ['tushar'],
    'निलेश': ['nilesh'],
    'हरी': ['hari'],
    'जावेद': ['javed'],
    'प्रांजल': ['pranjal'],
    'नवनाथ': ['navnath'],
    'दत्तात्रय': ['dattatray', 'dattatraya'],
    'दत्ता': ['datta'],
    'दत्त': ['datta', 'datt'],
    'विठ्ठल': ['vitthal', 'vithal'],
    'पांडुरंग': ['pandurang'],
    'गजानन': ['gajanan'],
    'भैरवनाथ': ['bhairavnath'],
    'वैभव': ['vaibhav'],
    'संतोष': ['santosh'],
    'प्रथमेश': ['prathamesh'],
    'अथर्व': ['atharva'],
    'आदित्य': ['aditya'],
    'स्वराज': ['swaraj'],
    'रेणुका': ['renuka'],
    'कालिका': ['kalika'],
    'दुर्गा': ['durga'],
    'अन्नपूर्णा': ['annapurna'],

    // Routes & Towns
    'आळंदी': ['alandi'],
    'चाकण': ['chakan'],
    'खेड': ['khed'],
    'राजगुरुनगर': ['rajgurunagar'],
    'राजगुरूनगर': ['rajgurunagar'],
    'भोसरी': ['bhosari'],
    'वाडा': ['wada', 'vada'],
    'मंचर': ['manchar'],
    'नारायणगाव': ['narayangaon'],
    'दावडी': ['dawadi', 'davdi'],
    'निमगाव': ['nimgaon'],
    'आंबेठाण': ['ambethan'],
    'महाळुंगे': ['mahalunge', 'mhalunge'],
    'म्हाळुंगे': ['mhalunge', 'mahalunge'],
    'महालुंगे': ['mahalunge', 'mhalunge'],
    'खराबवाडी': ['kharabwadi'],
    'मेडणकरवाडी': ['medankarwadi'],
    'मेदनकरवाडी': ['medankarwadi'],
    'नाणेकरवाडी': ['nanekarwadi'],
    'कुरुळी': ['kuruli'],
    'कुरूळी': ['kuruli'],
    'चिंबळी': ['chimbali'],
    'वाफगाव': ['wafgaon', 'vafgaon'],
    'कनेरसर': ['kanersar'],
    'तळेगाव': ['talegaon'],
    'शिक्रापूर': ['shikrapur'],
    'वाघोली': ['wagholi'],
    'मोशी': ['moshi'],
    'देहू': ['dehu'],
    'देहूरोड': ['dehuroad'],
    'पिंपरी': ['pimpri'],
    'चिंचवड': ['chinchwad'],
    'पुणे': ['pune'],
    'चऱ्होली': ['charholi'],
    'दिघी': ['dighi'],
    'रांजणगाव': ['ranjangaon'],
    'शिरूर': ['shirur'],
  };

  /// Standalone business/address suffixes that look cleaner space-separated if
  /// fused without a space in Marathi (e.g. 'रामकिराणा' -> 'Ram Kirana').
  static const Set<String> _spacedSuffixWords = {
    'किराणा',
    'किराना',
    'किरणा',
    'स्टोअर्स',
    'स्टोअर',
    'स्टोर्स',
    'स्टोर',
    'प्रोव्हिजन',
    'प्रोव्हिजन्स',
    'प्रोविजन',
    'प्रोविजन्स',
    'प्रोव्हीजन',
    'ट्रेडर्स',
    'ट्रेडर',
    'ट्रेडिंग',
    'सुपरमार्केट',
    'सुपर',
    'मार्केट',
    'मार्ट',
    'मॉल',
    'बझार',
    'बाजार',
    'बजार',
    'एंटरप्रायजेस',
    'एंटप्रायजेस',
    'एंटरप्रायझेस',
    'एंटरप्राइजेस',
    'एजन्सी',
    'एजन्सीज',
    'डिस्ट्रीब्युटर्स',
    'डिस्ट्रिब्युटर्स',
    'मेडिकल',
    'मेडिकल्स',
    'फार्मसी',
    'डेअरी',
    'बेकरी',
    'बेकर्स',
    'स्वीट्स',
    'स्विट्स',
    'जनरल',
    'व्हरायटी',
    'कलेक्शन',
    'सिलेक्शन',
    'सेंटर',
    'कॉर्नर',
    'केंद्र',
    'भांडार',
    'भंडार',
    'हार्डवेअर',
    'इलेक्ट्रिकल',
    'इलेक्ट्रिकल्स',
    'हॉटेल',
    'रेस्टॉरंट',
    'रोड',
    'चौक',
    'फाटा',
    'नाका',
    'हॉस्पिटल',
  };

  /// Clean readable Title-Case English display map for Devanagari shop/route/address words.
  static const Map<String, String> _displayWordMap = {
    // Common Maharashtrian first names & deity names
    'तुषार': 'Tushar',
    'राहुल': 'Rahul',
    'निलेश': 'Nilesh',
    'हरी': 'Hari',
    'हरि': 'Hari',
    'हरिओम': 'Hariom',
    'हरीओम': 'Hariom',
    'जावेद': 'Javed',
    'प्रकाश': 'Prakash',
    'विशाल': 'Vishal',
    'साई': 'Sai',
    'साईराम': 'Sairam',
    'साईनाथ': 'Sainath',
    'साईकृपा': 'Saikrupa',
    'श्री': 'Shree',
    'ओम': 'Om',
    'ओंकार': 'Omkar',
    'ओमकार': 'Omkar',
    'ोंकार': 'Omkar',
    'राम': 'Ram',
    'रामा': 'Rama',
    'रामदेव': 'Ramdev',
    'रामदास': 'Ramdas',
    'रामकृष्ण': 'Ramkrishna',
    'सीताराम': 'Sitaram',
    'राजेश्वर': 'Rajeshwar',
    'रामेश्वर': 'Rameshwar',
    'युवराज': 'Yuvraj',
    'यश': 'Yash',
    'यशवंत': 'Yashwant',
    'निखिल': 'Nikhil',
    'सतीश': 'Satish',
    'गणेश': 'Ganesh',
    'गणपती': 'Ganpati',
    'गजानन': 'Gajanan',
    'विनायक': 'Vinayak',
    'सिद्धिविनायक': 'Siddhivinayak',
    'सिद्धीविनायक': 'Siddhivinayak',
    'विघ्नहर्ता': 'Vighnaharta',
    'मोरया': 'Morya',
    'कृष्णकला': 'Krishnakala',
    'कृष्णा': 'Krishna',
    'कृष्ण': 'Krishna',
    'राधाकृष्ण': 'Radhakrishna',
    'राधा': 'Radha',
    'काव्या': 'Kavya',
    'आर्यन': 'Aryan',
    'साहिल': 'Sahil',
    'सहारा': 'Sahara',
    'संगम': 'Sangam',
    'श्रुती': 'Shruti',
    'मल्हार': 'Malhar',
    'मल्लिनाथजी': 'Mallinathji',
    'नागेश्वर': 'Nageshwar',
    'नागनाथ': 'Nagnath',
    'नवनाथ': 'Navnath',
    'गोरक्षनाथ': 'Gorakshnath',
    'भैरवनाथ': 'Bhairavnath',
    'तुळजाभवानी': 'Tuljabhavani',
    'तुळजाई': 'Tuljai',
    'तुळजा': 'Tulja',
    'तुलसी': 'Tulsi',
    'भवानी': 'Bhavani',
    'लक्ष्मी': 'Laxmi',
    'महालक्ष्मी': 'Mahalaxmi',
    'भाग्यलक्ष्मी': 'Bhagyalaxmi',
    'धनलक्ष्मी': 'Dhanlaxmi',
    'राजलक्ष्मी': 'Rajlaxmi',
    'महालक्षमी': 'Mahalaxmi',
    'बालाजी': 'Balaji',
    'व्यंकटेश': 'Vyankatesh',
    'तिरुपती': 'Tirupati',
    'हनुमान': 'Hanuman',
    'मारुती': 'Maruti',
    'बजरंग': 'Bajrang',
    'महादेव': 'Mahadev',
    'शंभो': 'Shambho',
    'शिवशंभो': 'Shivshambho',
    'शिव': 'Shiv',
    'शिवाजी': 'Shivaji',
    'संभाजी': 'Sambhaji',
    'शिवम': 'Shivam',
    'शंकर': 'Shankar',
    'पुरबजी': 'Purabji',
    'छत्रपती': 'Chhatrapati',
    'स्वराज': 'Swaraj',
    'स्वराज्य': 'Swarajya',
    'चौधरी': 'Chaudhary',
    'अरिहंत': 'Arihant',
    'वाघजाई': 'Waghjai',
    'वाघाई': 'Waghai',
    'दत्त': 'Datta',
    'दत्ता': 'Datta',
    'दत्तात्रय': 'Dattatray',
    'दत्तकृपा': 'Dattakrupa',
    'विठ्ठल': 'Vitthal',
    'विठ्ठलकृपा': 'Vitthalkrupa',
    'पांडुरंग': 'Pandurang',
    'रखुमाई': 'Rakhumai',
    'रुक्मिणी': 'Rukmini',
    'गोविंद': 'Govind',
    'गोपाळ': 'Gopal',
    'माधव': 'Madhav',
    'केशव': 'Keshav',
    'वासुदेव': 'Vasudev',
    'नारायण': 'Narayan',
    'सिद्धी': 'Siddhi',
    'सिद्धेश्वर': 'Siddheshwar',
    'रेणुका': 'Renuka',
    'कालिका': 'Kalika',
    'दुर्गा': 'Durga',
    'अंबा': 'Amba',
    'अंबिका': 'Ambika',
    'यमाई': 'Yamai',
    'जोगेश्वरी': 'Jogeshwari',
    'आशापुरी': 'Ashapuri',
    'सप्तशृंगी': 'Saptashrungi',
    'अन्नपूर्णा': 'Annapurna',
    'गायत्री': 'Gayatri',
    'सरस्वती': 'Saraswati',
    'सद्गुरू': 'Sadguru',
    'गुरु': 'Guru',
    'गुरू': 'Guru',
    'गुरुकृपा': 'Gurukrupa',
    'गुरुदत्त': 'Gurudatta',
    'संत': 'Sant',
    'संतकृपा': 'Santkrupa',
    'आई': 'Aai',
    'जय': 'Jay',

    // Common people names & surnames
    'अथर्व': 'Atharva',
    'आदित्य': 'Aditya',
    'अभिषेक': 'Abhishek',
    'अक्षय': 'Akshay',
    'अमर': 'Amar',
    'अमित': 'Amit',
    'अमोल': 'Amol',
    'आनंद': 'Anand',
    'अनिल': 'Anil',
    'अंकुश': 'Ankush',
    'अरुण': 'Arun',
    'अशोक': 'Ashok',
    'अविनाश': 'Avinash',
    'बबन': 'Baban',
    'बाळासाहेब': 'Balasaheb',
    'भाऊसाहेब': 'Bhausaheb',
    'चैतन्य': 'Chaitanya',
    'चेतन': 'Chetan',
    'दीपक': 'Deepak',
    'दिपक': 'Dipak',
    'दिलीप': 'Dilip',
    'धनंजय': 'Dhananjay',
    'दिनेश': 'Dinesh',
    'एकनाथ': 'Eknath',
    'गौरव': 'Gaurav',
    'गोरख': 'Gorakh',
    'हरिश्चंद्र': 'Harishchandra',
    'हेमंत': 'Hemant',
    'ईश्वर': 'Ishwar',
    'जगन्नाथ': 'Jagannath',
    'जयवंत': 'Jaywant',
    'जितेंद्र': 'Jitendra',
    'कैलास': 'Kailas',
    'कल्याण': 'Kalyan',
    'कमलाकर': 'Kamlakar',
    'किरण': 'Kiran',
    'किसन': 'Kisan',
    'मदन': 'Madan',
    'मधुकर': 'Madhukar',
    'महेश': 'Mahesh',
    'मंगेश': 'Mangesh',
    'मनीष': 'Manish',
    'मनोज': 'Manoj',
    'मयूर': 'Mayur',
    'मिलिंद': 'Milind',
    'मोहन': 'Mohan',
    'मुकेश': 'Mukesh',
    'नामदेव': 'Namdev',
    'नंदू': 'Nandu',
    'नरेंद्र': 'Narendra',
    'नितीन': 'Nitin',
    'पंकज': 'Pankaj',
    'परशुराम': 'Parshuram',
    'पवन': 'Pavan',
    'प्रदीप': 'Pradeep',
    'प्रमोद': 'Pramod',
    'प्रांजल': 'Pranjal',
    'प्रसाद': 'Prasad',
    'प्रशांत': 'Prashant',
    'प्रताप': 'Pratap',
    'प्रथमेश': 'Prathamesh',
    'प्रवीण': 'Pravin',
    'पुष्पा': 'Pushpa',
    'राघव': 'Raghav',
    'राज': 'Raj',
    'राजा': 'Raja',
    'राजेंद्र': 'Rajendra',
    'राजेश': 'Rajesh',
    'राजू': 'Raju',
    'राजु': 'Raju',
    'राकेश': 'Rakesh',
    'रमेश': 'Ramesh',
    'रणजीत': 'Ranjit',
    'रवींद्र': 'Ravindra',
    'रोहन': 'Rohan',
    'रोहित': 'Rohit',
    'रुद्रा': 'Rudra',
    'सचिन': 'Sachin',
    'सागर': 'Sagar',
    'समीर': 'Sameer',
    'संदीप': 'Sandeep',
    'संजय': 'Sanjay',
    'संकेत': 'Sanket',
    'संतोष': 'Santosh',
    'सौरभ': 'Saurabh',
    'शांताराम': 'Shantaram',
    'शरद': 'Sharad',
    'शशिकांत': 'Shashikant',
    'शेखर': 'Shekhar',
    'शुभम': 'Shubham',
    'सिद्धार्थ': 'Siddharth',
    'सोमनाथ': 'Somnath',
    'सुभाष': 'Subhash',
    'सुधीर': 'Sudhir',
    'सुहास': 'Suhas',
    'सुनील': 'Sunil',
    'सूरज': 'Suraj',
    'सुरेश': 'Suresh',
    'सुशांत': 'Sushant',
    'स्वप्निल': 'Swapnil',
    'तन्मय': 'Tanmay',
    'तेजस': 'Tejas',
    'तुकाराम': 'Tukaram',
    'उदय': 'Uday',
    'उमेश': 'Umesh',
    'वैभव': 'Vaibhav',
    'वैष्णवी': 'Vaishnavi',
    'वसंत': 'Vasant',
    'विजय': 'Vijay',
    'विकास': 'Vikas',
    'विक्रम': 'Vikram',
    'विलास': 'Vilas',
    'विनोद': 'Vinod',
    'विवेक': 'Vivek',
    'योगेश': 'Yogesh',
    'सुनीता': 'Sunita',
    'सविता': 'Savita',
    'सुजाता': 'Sujata',
    'सीता': 'Seeta',
    'गीता': 'Geeta',
    'मीरा': 'Meera',
    'पूजा': 'Pooja',
    'आरती': 'Aarti',
    'आशा': 'Asha',
    'निशा': 'Nisha',
    'प्रिया': 'Priya',
    'स्नेहा': 'Sneha',
    'पाटील': 'Patil',
    'देशमुख': 'Deshmukh',
    'कुलकर्णी': 'Kulkarni',
    'जाधव': 'Jadhav',
    'शिंदे': 'Shinde',
    'पवार': 'Pawar',
    'मोरे': 'More',
    'भोसले': 'Bhosale',
    'चव्हाण': 'Chavan',
    'सोनवणे': 'Sonawane',
    'गायकवाड': 'Gaikwad',
    'माने': 'Mane',
    'सावंत': 'Sawant',
    'कदम': 'Kadam',
    'काळे': 'Kale',
    'शेळके': 'Shelke',
    'ठोसर': 'Thosar',
    'मुळे': 'Mule',
    'लांडगे': 'Landge',
    'मेडणकर': 'Medankar',
    'बिरदवडे': 'Birdawade',
    'आव्हाड': 'Avhad',
    'खैरे': 'Khaire',
    'रक्षे': 'Rakshe',
    'कड': 'Kad',
    'घुले': 'Ghule',
    'धमाले': 'Dhamale',
    'वाघ': 'Wagh',
    'गोरे': 'Gore',
    'फुगे': 'Phuge',
    'लांडे': 'Lande',
    'बनसोडे': 'Bansode',
    'कांबळे': 'Kamble',
    'गवळी': 'Gawali',
    'माळी': 'Mali',
    'तेली': 'Teli',
    'सुतार': 'Sutar',
    'कुंभार': 'Kumbhar',
    'महाजन': 'Mahajan',
    'अग्रवाल': 'Agrawal',
    'ओसवाल': 'Oswal',
    'जैन': 'Jain',
    'गुप्ता': 'Gupta',
    'शर्मा': 'Sharma',
    'पटेल': 'Patel',
    'शहा': 'Shah',
    'गांधी': 'Gandhi',
    'मुथा': 'Mutha',
    'लुणावत': 'Lunawat',
    'चोरडिया': 'Chordiya',
    'बंब': 'Bamb',
    'कटारिया': 'Katariya',
    'बोरा': 'Bora',
    'पगारिया': 'Pagariya',
    'गादिया': 'Gadiya',
    'मांजरे': 'Manjare',

    // Business & trade terms (singular, plural, alternate Marathi spellings)
    'प्रोव्हिजन': 'Provision',
    'प्रोव्हिजन्स': 'Provisions',
    'प्रोव्हीजन': 'Provision',
    'प्रोव्हीजन्स': 'Provisions',
    'प्रोविजन': 'Provision',
    'प्रोविजन्स': 'Provisions',
    'स्टोअर्स': 'Stores',
    'स्टोअर': 'Store',
    'स्टोर्स': 'Stores',
    'स्टोर': 'Store',
    'किराणा': 'Kirana',
    'किराना': 'Kirana',
    'किरणा': 'Kirana',
    'भुसार': 'Bhusar',
    'सुपर': 'Super',
    'मिनी': 'Mini',
    'मार्केट': 'Market',
    'यार्ड': 'Yard',
    'ट्रेडर्स': 'Traders',
    'ट्रेडर': 'Trader',
    'ट्रेडिंग': 'Trading',
    'ट्रेडींग': 'Trading',
    'जनरल': 'General',
    'जर्नल': 'General',
    'जनरल्स': 'Generals',
    'मार्ट': 'Mart',
    'मॉल': 'Mall',
    'बझार': 'Bazar',
    'बाजार': 'Bazar',
    'बजार': 'Bazar',
    'डेअरी': 'Dairy',
    'दुध': 'Milk',
    'दूध': 'Milk',
    'शॉपी': 'Shopee',
    'शॉप': 'Shop',
    'शॉप्स': 'Shops',
    'व्हरायटी': 'Variety',
    'व्हरायटीज': 'Varieties',
    'कंपनी': 'Company',
    'मेडिकल': 'Medical',
    'मेडिकल्स': 'Medicals',
    'मेडिको': 'Medico',
    'फार्मसी': 'Pharmacy',
    'केमिस्ट': 'Chemist',
    'बेकरी': 'Bakery',
    'बेकर्स': 'Bakers',
    'केक्स': 'Cakes',
    'स्वीट्स': 'Sweets',
    'स्विट्स': 'Sweets',
    'स्वीट': 'Sweet',
    'स्विट': 'Sweet',
    'सेल्स': 'Sales',
    'सेल': 'Sale',
    'कॉर्पोरेशन': 'Corporation',
    'इंटरप्रायजेस': 'Enterprises',
    'इंटरप्राईजेस': 'Enterprises',
    'इंटरप्रायझेस': 'Enterprises',
    'इंटरप्राइजेस': 'Enterprises',
    'इंटरपायजेस': 'Enterprises',
    'इंटरप्राईज': 'Enterprise',
    'इंटरप्रायझ': 'Enterprise',
    'केक': 'Cake',
    'हेल्थ': 'Health',
    'प्लस': 'Plus',
    'बिग': 'Big',
    'डिस्काउंट': 'Discount',
    'रिव्हर': 'River',
    'हाऊस': 'House',
    'हाउस': 'House',
    'सनराईज': 'Sunrise',
    'सनराइज': 'Sunrise',
    'डेपो': 'Depot',
    'ऑइल': 'Oil',
    'ऑईल': 'Oil',
    'चॉइस': 'Choice',
    'चॉईस': 'Choice',
    'नेक्टर': 'Nectar',
    'फार्मा': 'Pharma',
    'मिसळ': 'Misal',
    'वडेवाले': 'Wadewale',
    'शॉपिं': 'Shopee',
    'शॉपिंग': 'Shopping',
    'अमुल': 'Amul',
    'सतिश': 'Satish',
    'घाटकर': 'Ghatkar',
    'चंदन': 'Chandan',
    'अभिनंदन': 'Abhinandan',
    'नंदन': 'Nandan',
    'वंदना': 'Vandana',
    'अर्बन': 'Urban',
    'आर्णव': 'Arnav',
    'अर्णव': 'Arnav',
    'सार्थक': 'Sarthak',
    'स्वामी': 'Swami',
    'स्वामीकृपा': 'Swamikrupa',
    'स्वयंभू': 'Swayambhu',
    'योगेश्वर': 'Yogeshwar',
    'कुंडेश्वर': 'Kundeshwar',
    'ज्ञानेश्वर': 'Dnyaneshwar',
    'ज्ञानेश': 'Dnyanesh',
    'ज्ञानंदा': 'Dnyananda',
    'ज्ञाननंदा': 'Dnyanananda',
    'द्वारका': 'Dwarka',
    'प्रज्वलराजे': 'Prajwalraje',
    'कमलेश': 'Kamlesh',
    'पुष्कराज': 'Pushkaraj',
    'पुजा': 'Pooja',
    'गिता': 'Geeta',
    'इनामदार': 'Inamdar',
    'नटवरलाल': 'Natwarlal',
    'घेवरचंद': 'Ghevarchand',
    'मिरजे': 'Mirje',
    'आपला': 'Aapla',
    'सॉवरिया': 'Sawariya',
    'प्रणित': 'Pranit',
    'प्रणिता': 'Pranita',
    'कृष्णाई': 'Krushnai',
    'बोरहाडेवाडी': 'Borhadewadi',
    'फरसाण': 'Farsan',
    'नमकीन': 'Namkeen',
    'हॉटेल': 'Hotel',
    'रेस्टॉरंट': 'Restaurant',
    'कॅफे': 'Cafe',
    'टी': 'Tea',
    'चहा': 'Tea',
    'स्टॉल': 'Stall',
    'मेस': 'Mess',
    'पार्लर': 'Parlour',
    'कोल्ड्रिंक्स': 'Colddrinks',
    'आईस्क्रीम': 'Icecream',
    'आइसक्रीम': 'Icecream',
    'अमूल': 'Amul',
    'नॅशनल': 'National',
    'स्मार्ट': 'Smart',
    'मॉडर्न': 'Modern',
    'रॉयल': 'Royal',
    'क्वालिटी': 'Quality',
    'न्यू': 'New',
    'नवीन': 'New',
    'होलसेल': 'Wholesale',
    'रिटेल': 'Retail',
    'एजन्सी': 'Agency',
    'एजन्सीज': 'Agencies',
    'एजन्सीस': 'Agencies',
    'एजंसी': 'Agency',
    'डिस्ट्रीब्युटर्स': 'Distributors',
    'डिस्ट्रिब्युटर्स': 'Distributors',
    'सप्लायर्स': 'Suppliers',
    'एंटरप्रायजेस': 'Enterprises',
    'एंटप्रायजेस': 'Enterprises',
    'एंटरप्रायझेस': 'Enterprises',
    'एन्टरप्रायजेस': 'Enterprises',
    'एन्टरप्राइजेस': 'Enterprises',
    'एंटरप्राइजेस': 'Enterprises',
    'एंटरप्राइज': 'Enterprise',
    'एन्टरप्राइज': 'Enterprise',
    'ब्रदर्स': 'Brothers',
    'सन्स': 'Sons',
    'फॅमिली': 'Family',
    'डेली': 'Daily',
    'नीड्स': 'Needs',
    'फ्रेश': 'Fresh',
    'प्युअर': 'Pure',
    'फूड': 'Food',
    'फूड्स': 'Foods',
    'ड्रायफ्रुट्स': 'Dryfruits',
    'मसाले': 'Masale',
    'मिल्स': 'Mills',
    'कृपा': 'Krupa',
    'माता': 'Mata',
    'माऊली': 'Mauli',
    'माउली': 'Mauli',
    'सेवा': 'Seva',
    'संसार': 'Sansar',
    'सुविधा': 'Suvidha',
    'केंद्र': 'Kendra',
    'भांडार': 'Bhandar',
    'भंडार': 'Bhandar',
    'सेंटर': 'Center',
    'कॉर्नर': 'Corner',
    'पॉईंट': 'Point',
    'पॉइंट': 'Point',
    'प्लाझा': 'Plaza',
    'पॅलेस': 'Palace',
    'कलेक्शन': 'Collection',
    'सिलेक्शन': 'Selection',
    'इम्पोरियम': 'Emporium',
    'स्टेशनरी': 'Stationery',
    'कॉस्मेटिक': 'Cosmetic',
    'कॉस्मेटिक्स': 'Cosmetics',
    'हार्डवेअर': 'Hardware',
    'इलेक्ट्रिकल': 'Electrical',
    'इलेक्ट्रिकल्स': 'Electricals',
    'मोबाईल': 'Mobile',
    'मोबाईल्स': 'Mobiles',
    'गार्मेंट्स': 'Garments',
    'फॅशन': 'Fashion',
    'फॅन्सी': 'Fancy',
    'हॅप्पी': 'Happy',
    'फूटवेअर': 'Footwear',
    'ज्वेलर्स': 'Jewellers',
    'कापड': 'Kapad',
    'ॲग्रो': 'Agro',
    'एग्रो': 'Agro',
    'कृषी': 'Krishi',
    'वस्तू': 'Vastu',
    'विक्री': 'Vikri',
    'दुकान': 'Dukan',
    'सुपरमार्केट': 'Supermarket',
    'सिटी': 'City',
    'सारा': 'Sara',
    'सारासिटी': 'Saracity',

    // Address, landmark & junction words
    'समोर': 'Opposite',
    'जवळ': 'Near',
    'मागे': 'Behind',
    'पाठीमागे': 'Behind',
    'शेजारी': 'Beside',
    'पुढे': 'Front',
    'रोड': 'Road',
    'मार्ग': 'Marg',
    'चौक': 'Chowk',
    'नगर': 'Nagar',
    'गाव': 'Gaon',
    'वाडी': 'Wadi',
    'पुर': 'Pur',
    'पूर': 'Pur',
    'पेठ': 'Peth',
    'आळी': 'Aali',
    'गल्ली': 'Galli',
    'कॉलनी': 'Colony',
    'सोसायटी': 'Society',
    'कॉम्प्लेक्स': 'Complex',
    'अपार्टमेंट': 'Apartment',
    'बंगला': 'Bangla',
    'फाटा': 'Phata',
    'नाका': 'Naka',
    'स्टँड': 'Stand',
    'बस': 'Bus',
    'स्टेशन': 'Station',
    'मंदिर': 'Mandir',
    'मंदीर': 'Mandir',
    'हायस्कूल': 'Highschool',
    'कॉलेज': 'College',
    'शाळा': 'School',
    'हॉस्पिटल': 'Hospital',
    'बँक': 'Bank',
    'मेन': 'Main',
    'मुख्य': 'Main',
    'अँड': '&',
    'ॲन्ड': '&',
    'एंड': '&',
    'एन्ड': '&',
    'आणि': '&',
    'व': '&',

    // Maharashtra / Pune / Khed / Chakan / PCMC towns, villages & routes
    'चाकण': 'Chakan',
    'खेड': 'Khed',
    'राजगुरुनगर': 'Rajgurunagar',
    'राजगुरूनगर': 'Rajgurunagar',
    'वाडा': 'Wada',
    'मंचर': 'Manchar',
    'नारायणगाव': 'Narayangaon',
    'कळंब': 'Kalamb',
    'घोडेगाव': 'Ghodegaon',
    'आंबेगाव': 'Ambegaon',
    'दावडी': 'Dawadi',
    'निमगाव': 'Nimgaon',
    'मरकळ': 'Markal',
    'कुरुळी': 'Kuruli',
    'कुरूळी': 'Kuruli',
    'कडचीवाडी': 'Kadachiwadi',
    'नाणेकरवाडी': 'Nanekarwadi',
    'मेडणकरवाडी': 'Medankarwadi',
    'मेदनकरवाडी': 'Medankarwadi',
    'बालाजीनगर': 'Balajinagar',
    'आंबेठाण': 'Ambethan',
    'वासुली': 'Vasuli',
    'वाफगाव': 'Wafgaon',
    'वाफगावं': 'Wafgaon',
    'कनेरसर': 'Kanersar',
    'आळंदी': 'Alandi',
    'भोसरी': 'Bhosari',
    'पुणे': 'Pune',
    'वाघोली': 'Wagholi',
    'मोशी': 'Moshi',
    'पिंपरी': 'Pimpri',
    'चिंचवड': 'Chinchwad',
    'निगडी': 'Nigdi',
    'आकुर्डी': 'Akurdi',
    'वाकड': 'Wakad',
    'हिंजवडी': 'Hinjawadi',
    'रावेत': 'Ravet',
    'दिघी': 'Dighi',
    'चऱ्होली': 'Charholi',
    'चर्होली': 'Charholi',
    'धानोरी': 'Dhanori',
    'लोहगाव': 'Lohgaon',
    'येरवडा': 'Yerwada',
    'हडपसर': 'Hadapsar',
    'खराडी': 'Kharadi',
    'देहू': 'Dehu',
    'देहूरोड': 'Dehuroad',
    'राक्षेवाडी': 'Rakshewadi',
    'खराबवाडी': 'Kharabwadi',
    'म्हाळुंगे': 'Mhalunge',
    'महाळुंगे': 'Mahalunge',
    'महालुंगे': 'Mahalunge',
    'चिंबळी': 'Chimbali',
    'शिक्रापूर': 'Shikrapur',
    'तळेगाव': 'Talegaon',
    'सणसवाडी': 'Sanaswadi',
    'रांजणगाव': 'Ranjangaon',
    'कारेगाव': 'Karegaon',
    'शिरूर': 'Shirur',
    'लोणीकंद': 'Lonikand',
    'पाईट': 'Pait',
    'कडूस': 'Kadus',
    'पाबळ': 'Pabal',
    'भाम': 'Bham',
    'शेलपिंपळगाव': 'Shel Pimpalgaon',
    'कोयाळी': 'Koyali',
    'धानोरे': 'Dhanore',
    'केळगाव': 'Kelgaon',
    'गोलेगाव': 'Golegaon',
    'रोहकल': 'Rohakal',
    'चांदोली': 'Chandoli',
    'पाडळी': 'Padali',
    'कोरेगाव': 'Koregaon',
    'मोई': 'Moi',
    'निघोजे': 'Nighoje',
  };

  static final RegExp _devanagariRegex = RegExp(r'[\u0900-\u097F]');

  static bool hasDevanagari(String text) => _devanagariRegex.hasMatch(text);

  static String _capitalize(String s) {
    if (s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }

  /// Strips ZWJ/ZWNJ (used in Marathi eyelash `र्‍`) and normalizes nukta pairs
  /// before dictionary matching or transliteration.
  static String _cleanDevanagariWord(String word) {
    return word
        .replaceAll('\u200D', '')
        .replaceAll('\u200C', '')
        .replaceAll('क़', 'क')
        .replaceAll('ख़', 'ख')
        .replaceAll('ग़', 'ग');
  }

  static const Set<String> _labialConsonants = {'प', 'फ', 'ब', 'भ', 'म'};

  /// Phonetic transliterator tuned specifically for readable Marathi/Hindi English
  /// names (distinguishes explicit `ा` matra from implicit schwa, handles
  /// anusvara assimilation `ं -> m` before labials, keeps conjunct endings like
  /// `-ya`/`-ra`, and uses natural `'i'`/`'u'` endings).
  static String _toReadableEnglishPhonetic(String input) {
    final chars = _cleanDevanagariWord(input).split('');
    final n = chars.length;
    final tokens =
        <({String latin, bool isImplicitSchwa, bool endsConjunct})>[];

    const displayVowels = {
      'अ': 'a',
      'आ': 'a',
      'इ': 'i',
      'ई': 'i',
      'उ': 'u',
      'ऊ': 'u',
      'ऋ': 'ru',
      'ए': 'e',
      'ऐ': 'ai',
      'ओ': 'o',
      'औ': 'au',
      'अं': 'am',
      'अः': 'ah',
      'ऑ': 'o',
      'ॲ': 'a',
    };
    const displayMatras = {
      'ा': 'a',
      'ि': 'i',
      'ी': 'i',
      'ु': 'u',
      'ू': 'u',
      'ृ': 'ru',
      'े': 'e',
      'ै': 'ai',
      'ो': 'o',
      'ौ': 'au',
      'ं': 'n',
      'ँ': 'n',
      'ः': 'h',
      'ॅ': 'a',
      'ॉ': 'o',
      '्': '',
    };

    String mapAnusvara(int atIdx) {
      if (atIdx + 1 < n && _labialConsonants.contains(chars[atIdx + 1])) {
        return 'm';
      }
      if (atIdx + 1 >= n) return 'm';
      return 'n';
    }

    int i = 0;
    while (i < n) {
      final c = chars[i];
      // Handle nukta pairs (`ज़ -> z`, `फ़ -> f`, `ड़ -> d`, `ढ़ -> dh`)
      if (c == 'ज' && i + 1 < n && chars[i + 1] == '़') {
        i++; // move to nukta, handle consonant as 'z'
        if (i + 1 < n && chars[i + 1] == '्') {
          tokens.add((latin: 'z', isImplicitSchwa: false, endsConjunct: false));
          i += 2;
        } else if (i + 1 < n && displayMatras.containsKey(chars[i + 1])) {
          final m = chars[i + 1];
          final mLat = (m == 'ं' || m == 'ँ')
              ? 'a${mapAnusvara(i + 1)}'
              : displayMatras[m]!;
          tokens.add((
            latin: 'z$mLat',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
          i += 2;
        } else {
          tokens.add((latin: 'za', isImplicitSchwa: true, endsConjunct: false));
          i++;
        }
        continue;
      }
      if (c == 'फ' && i + 1 < n && chars[i + 1] == '़') {
        i++;
        if (i + 1 < n && chars[i + 1] == '्') {
          tokens.add((latin: 'f', isImplicitSchwa: false, endsConjunct: false));
          i += 2;
        } else if (i + 1 < n && displayMatras.containsKey(chars[i + 1])) {
          final m = chars[i + 1];
          final mLat = (m == 'ं' || m == 'ँ')
              ? 'a${mapAnusvara(i + 1)}'
              : displayMatras[m]!;
          tokens.add((
            latin: 'f$mLat',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
          i += 2;
        } else {
          tokens.add((latin: 'fa', isImplicitSchwa: true, endsConjunct: false));
          i++;
        }
        continue;
      }
      if (c == '़') {
        i++;
        continue;
      }
      // Handle `ज्ञ` (`ज + ् + ञ` = Marathi `dny`) cleanly
      if (c == 'ज' &&
          i + 2 < n &&
          chars[i + 1] == '्' &&
          chars[i + 2] == 'ञ') {
        i += 2;
        if (i + 1 < n && chars[i + 1] == '्') {
          tokens.add((
            latin: 'dny',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
          i += 2;
        } else if (i + 1 < n && (chars[i + 1] == 'ं' || chars[i + 1] == 'ँ')) {
          tokens.add((
            latin: 'dnya${mapAnusvara(i + 1)}',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
          i += 2;
        } else if (i + 1 < n && displayMatras.containsKey(chars[i + 1])) {
          final matra = chars[i + 1];
          final mLat = displayMatras[matra]!;
          i += 2;
          String nasal = '';
          if (i < n && (chars[i] == 'ं' || chars[i] == 'ँ')) {
            nasal = mapAnusvara(i);
            i++;
          }
          tokens.add((
            latin: 'dny$mLat$nasal',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
        } else {
          tokens.add((
            latin: 'dnya',
            isImplicitSchwa: false,
            endsConjunct: true,
          ));
          i++;
        }
        continue;
      }
      if (displayVowels.containsKey(c)) {
        var v = displayVowels[c]!;
        if (c == 'ओ' &&
            i + 1 < n &&
            (chars[i + 1] == 'ं' || chars[i + 1] == 'ँ')) {
          v = 'o${mapAnusvara(i + 1)}';
          i += 2;
        } else if (c == 'आ' && i + 1 < n && chars[i + 1] == 'ई') {
          v = 'aai';
          i += 2;
        } else {
          i++;
        }
        tokens.add((latin: v, isImplicitSchwa: false, endsConjunct: false));
      } else if (_consonants.containsKey(c)) {
        final base = _consonants[c]!;
        final hadHalantBefore = i >= 2 && chars[i - 1] == '्';
        if (i + 1 < n && chars[i + 1] == '्') {
          tokens.add((
            latin: base,
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
          i += 2;
        } else if (i + 1 < n && (chars[i + 1] == 'ं' || chars[i + 1] == 'ँ')) {
          tokens.add((
            latin: '${base}a${mapAnusvara(i + 1)}',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
          i += 2;
        } else if (i + 1 < n && displayMatras.containsKey(chars[i + 1])) {
          final matra = chars[i + 1];
          final mLat = displayMatras[matra]!;
          i += 2;
          // Consume trailing anusvara right after a vowel matra (e.g. प्रांजल, शांती)
          String nasal = '';
          if (i < n && (chars[i] == 'ं' || chars[i] == 'ँ')) {
            nasal = mapAnusvara(i);
            i++;
          }
          tokens.add((
            latin: '$base$mLat$nasal',
            isImplicitSchwa: false,
            endsConjunct: false,
          ));
        } else {
          final isTrailingConjunct =
              hadHalantBefore && (c == 'य' || c == 'र' || c == 'व');
          tokens.add((
            latin: '${base}a',
            isImplicitSchwa: !isTrailingConjunct,
            endsConjunct: isTrailingConjunct,
          ));
          i++;
        }
      } else if (c == 'ं' || c == 'ँ') {
        tokens.add((
          latin: mapAnusvara(i),
          isImplicitSchwa: false,
          endsConjunct: false,
        ));
        i++;
      } else if (displayMatras.containsKey(c)) {
        tokens.add((
          latin: displayMatras[c]!,
          isImplicitSchwa: false,
          endsConjunct: false,
        ));
        i++;
      } else {
        tokens.add((latin: c, isImplicitSchwa: false, endsConjunct: false));
        i++;
      }
    }

    if (tokens.isEmpty) return '';

    final lastIdx = tokens.length - 1;
    final finalTokenTrimsSchwa =
        tokens.length > 1 &&
        tokens[lastIdx].isImplicitSchwa &&
        !tokens[lastIdx].endsConjunct &&
        tokens[lastIdx].latin.endsWith('a') &&
        tokens[lastIdx].latin.length > 1;

    // Internal schwa syncope for longer CVCVCV sequences where deletion doesn't
    // break an existing consonant cluster or starve a trimmed final CVC syllable.
    final out = List<String>.generate(tokens.length, (k) => tokens[k].latin);
    for (int k = 1; k < tokens.length - 1; k++) {
      if (finalTokenTrimsSchwa && k == lastIdx - 1) continue;
      final tok = tokens[k];
      final prevEndsVowel =
          out[k - 1].isNotEmpty &&
          'aeiou'.contains(out[k - 1][out[k - 1].length - 1]);
      final nextStartsVowel =
          tokens[k + 1].latin.isNotEmpty &&
          'aeiou'.contains(tokens[k + 1].latin[0]);
      if (tok.isImplicitSchwa &&
          !prevEndsVowel &&
          !nextStartsVowel &&
          out[k].endsWith('a') &&
          out[k].length > 1) {
        out[k] = out[k].substring(0, out[k].length - 1);
      }
    }

    // Trim trailing UNMARKED inherent schwa on multi-syllable words (never trim explicit `ा`!).
    if (finalTokenTrimsSchwa) {
      out[lastIdx] = out[lastIdx].substring(0, out[lastIdx].length - 1);
    }

    return out.join().replaceAll('vh', 'v');
  }

  /// Checks whether [clean] splits cleanly into known `_displayWordMap` entries
  /// at a full Devanagari syllable boundary (so fused names like साईकृपा or
  /// रामकिराणा render as `Saikrupa` / `Ram Kirana`).
  static String? _tryCompoundDictionarySplit(String clean) {
    if (clean.runes.length < 4) return null;
    for (int cut = 2; cut <= clean.length - 2; cut++) {
      // Avoid slicing in the middle of a matra / halant sequence
      final nextCh = clean[cut];
      if (_matras.containsKey(nextCh) || nextCh == '्' || nextCh == '़') {
        continue;
      }
      final left = clean.substring(0, cut);
      final right = clean.substring(cut);
      final leftHit = _displayWordMap[left];
      final rightHit = _displayWordMap[right];
      if (leftHit != null && rightHit != null) {
        if (_spacedSuffixWords.contains(right)) {
          return '$leftHit $rightHit';
        }
        return '$leftHit${rightHit.toLowerCase()}';
      }
    }
    return null;
  }

  static String _transliterateDevanagariWord(String word) {
    if (word.isEmpty || !hasDevanagari(word)) return word;
    final normalized = _cleanDevanagariWord(word);
    final clean = normalized.replaceAll(
      RegExp(r'[^\u0900-\u097Fa-zA-Z0-9-]'),
      '',
    );
    if (_displayWordMap.containsKey(clean)) {
      return normalized.replaceFirst(clean, _displayWordMap[clean]!);
    }
    final split = _tryCompoundDictionarySplit(clean);
    if (split != null) {
      return normalized.replaceFirst(clean, split);
    }
    final raw = _toReadableEnglishPhonetic(clean);
    if (raw.isEmpty) return normalized;
    return normalized.replaceFirst(clean, _capitalize(raw));
  }

  /// Converts Marathi/Devanagari shop, route, or address names into clean readable English.
  static String toEnglishDisplay(String text) {
    final explicitName = toProperEnglishName(text);
    if (explicitName != text && !hasDevanagari(explicitName)) {
      return explicitName;
    }
    if (text.trim().isEmpty || !hasDevanagari(text)) return text;
    final matches = RegExp(
      r'[\u0900-\u097F]+|[^\u0900-\u097F]+',
    ).allMatches(text);
    final out = StringBuffer();
    for (final m in matches) {
      final seg = m.group(0)!;
      if (hasDevanagari(seg)) {
        out.write(_transliterateDevanagariWord(seg));
      } else {
        out.write(seg);
      }
    }
    return out.toString();
  }

  static String formatDisplay(String text, {required bool englishMode}) =>
      englishMode ? toEnglishDisplay(text) : toMarathiDisplay(text);

  static const Map<String, String> _consonants = {
    'क': 'k',
    'ख': 'kh',
    'ग': 'g',
    'घ': 'gh',
    'ङ': 'ng',
    'च': 'ch',
    'छ': 'chh',
    'ज': 'j',
    'झ': 'jh',
    'ञ': 'ny',
    'ट': 't',
    'ठ': 'th',
    'ड': 'd',
    'ढ': 'dh',
    'ण': 'n',
    'त': 't',
    'थ': 'th',
    'द': 'd',
    'ध': 'dh',
    'न': 'n',
    'प': 'p',
    'फ': 'ph',
    'ब': 'b',
    'भ': 'bh',
    'म': 'm',
    'य': 'y',
    'र': 'r',
    'ल': 'l',
    'व': 'v',
    'श': 'sh',
    'ष': 'sh',
    'स': 's',
    'ह': 'h',
    'ळ': 'l',
    'क्ष': 'ksh',
    'ज्ञ': 'dny',
  };

  static const Map<String, String> _vowels = {
    'अ': 'a',
    'आ': 'aa',
    'इ': 'i',
    'ई': 'ee',
    'उ': 'u',
    'ऊ': 'oo',
    'ऋ': 'ru',
    'ए': 'e',
    'ऐ': 'ai',
    'ओ': 'o',
    'औ': 'au',
    'अं': 'am',
    'अः': 'ah',
    'ऑ': 'o',
    'ॲ': 'a',
  };

  static const Map<String, String> _matras = {
    'ा': 'a',
    'ि': 'i',
    'ी': 'ee',
    'ु': 'u',
    'ू': 'oo',
    'ृ': 'ru',
    'े': 'e',
    'ै': 'ai',
    'ो': 'o',
    'ौ': 'au',
    'ं': 'n',
    'ँ': 'n',
    'ः': 'h',
    'ॅ': 'a',
    'ॉ': 'o',
    '्': '',
  };

  /// Transliterates Devanagari characters into Latin phonetic string for fuzzy search.
  static String toLatinPhonetic(String text) {
    final buffer = StringBuffer();
    final chars = text.split('');
    final n = chars.length;

    for (int i = 0; i < n; i++) {
      final c = chars[i];
      if (_vowels.containsKey(c)) {
        buffer.write(_vowels[c]);
      } else if (_consonants.containsKey(c)) {
        final base = _consonants[c]!;
        if (i + 1 < n && chars[i + 1] == '्') {
          buffer.write(base);
          i++; // skip halant
        } else if (i + 1 < n && _matras.containsKey(chars[i + 1])) {
          buffer.write(base);
          buffer.write(_matras[chars[i + 1]]);
          i++; // skip matra
        } else {
          buffer.write('${base}a');
        }
      } else if (_matras.containsKey(c)) {
        buffer.write(_matras[c]);
      } else {
        buffer.write(c);
      }
    }

    return buffer.toString().toLowerCase();
  }

  /// Normalizes English text for flexible matching:
  /// - 'w' -> 'v'
  /// - 'ee' -> 'i'
  /// - 'oo' -> 'u'
  /// - 'sh' -> 's'
  /// - 'aa' -> 'a'
  static String normalize(String s) {
    return s
        .toLowerCase()
        .replaceAll('w', 'v')
        .replaceAll('ee', 'i')
        .replaceAll('oo', 'u')
        .replaceAll('sh', 's')
        .replaceAll('aa', 'a')
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  /// Checks if [target] matches [query] using:
  /// 1. Direct contains (case insensitive)
  /// 2. Dictionary keyword lookup
  /// 3. Phonetic transliteration
  /// 4. Normalized phonetic fuzzy match
  static bool matches(String target, String query) {
    if (query.trim().isEmpty) return true;
    final cleanQuery = query.trim().toLowerCase();
    final cleanTarget = target.trim().toLowerCase();

    // 1. Direct match (covers Marathi-to-Marathi and exact English matches)
    if (cleanTarget.contains(cleanQuery)) return true;

    // Collect all search representations of target
    final targetWords = <String>[cleanTarget];

    // Add dictionary mappings
    for (final entry in _dictionary.entries) {
      if (cleanTarget.contains(entry.key)) {
        targetWords.addAll(entry.value);
      }
    }

    // Add algorithmic transliterations (both phonetic & readable English display)
    final latin = toLatinPhonetic(cleanTarget);
    targetWords.add(latin);
    targetWords.addAll(latin.split(RegExp(r'\s+')));
    final displayEn = toEnglishDisplay(cleanTarget).toLowerCase();
    if (displayEn.isNotEmpty) {
      targetWords.add(displayEn);
      targetWords.addAll(displayEn.split(RegExp(r'\s+')));
    }

    // Build normalized versions
    final normalizedTargets = targetWords
        .map(normalize)
        .where((s) => s.isNotEmpty)
        .toList();
    final queryTokens = cleanQuery
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    // Every token in query must match at least one token/keyword of target
    return queryTokens.every((qToken) {
      final normQ = normalize(qToken);
      for (final w in targetWords) {
        if (w.contains(qToken)) return true;
      }
      for (final nw in normalizedTargets) {
        if (nw.contains(normQ)) return true;
      }
      return false;
    });
  }
}

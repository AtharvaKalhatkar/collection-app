class MarathiSearchHelper {
  static Map<String, String> _explicitDisplayNames = {};
  static Map<String, String> _reverseExplicitDisplayNames = {};
  static final _documents = <String, _SearchDocument>{};
  static final _queries = <String, MarathiSearchQuery>{};
  static final _englishDisplayCache = <String, String>{};
  static final _nonLatin = RegExp(r'[^a-z0-9]');
  static final _searchSeparators = RegExp(r'[^a-z0-9\u0900-\u097f]+');
  static final _spaces = RegExp(r'\s+');
  static final _invisible = RegExp(r'[\u200B-\u200D\uFEFF]');
  static final _nativeDigits = RegExp(r'[०-९]');

  static V _remember<V>(Map<String, V> cache, String key, V value, int limit) {
    if (cache.length >= limit) cache.remove(cache.keys.first);
    cache[key] = value;
    return value;
  }

  static String _searchText(String text) => text
      .toLowerCase()
      .replaceAll(_invisible, '')
      .replaceAllMapped(_nativeDigits, (m) => '${m[0]!.codeUnitAt(0) - 0x0966}')
      .replaceAll(_searchSeparators, ' ')
      .trim()
      .replaceAll(_spaces, ' ');

  /// Compile once before scanning a list. Cached documents are keyed by text,
  /// so renamed parties never reuse stale names or identifiers.
  static MarathiSearchQuery prepareQuery(String query) {
    final key = _searchText(query);
    // Punctuation alone must not turn into a query that matches every record.
    final cacheKey = key.isEmpty && query.trim().isNotEmpty ? '\u0000' : key;
    return _queries[cacheKey] ??
        _remember(
          _queries,
          cacheKey,
          MarathiSearchQuery._(key, query.trim().isEmpty),
          128,
        );
  }

  static _SearchDocument _document(String target) {
    final cached = _documents[target];
    if (cached != null) return cached;
    final clean = _searchText(target);
    final words = <String>{clean};
    final names = <String>{clean};
    final sources = <String>{target};
    final nativeAlias =
        _reverseExplicitDisplayNames[normalizeDisplayNameKey(target)];
    if (nativeAlias != null) sources.add(nativeAlias);
    for (final source in sources) {
      final display = _searchText(toEnglishDisplay(source));
      if (display.isNotEmpty) {
        words.add(display);
        names.add(display);
      }
      if (!hasDevanagari(source)) continue;
      final native = _searchText(source);
      words.add(native);
      names.add(native);
      words.add(_searchText(toLatinPhonetic(native)));
      for (final entry in _dictionary.entries) {
        if (native.contains(entry.key)) words.addAll(entry.value);
      }
    }
    final normalized = words
        .map(normalize)
        .where((w) => w.isNotEmpty)
        .toSet()
        .toList();
    return _remember(
      _documents,
      target,
      _SearchDocument(clean, words.toList(), normalized, names.toList()),
      8192,
    );
  }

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
    _documents.clear();
    _queries.clear();
    _englishDisplayCache.clear();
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
    'माल': 'Maal',
    'समर्थ': 'Samarth',
    'परिवार': 'Parivar',
    'मित्र': 'Mitra',
    'समृद्धी': 'Samruddhi',
    'शक्ती': 'Shakti',
    'भक्ती': 'Bhakti',
    'प्रगती': 'Pragati',
    'उन्नती': 'Unnati',
    'संकल्प': 'Sankalp',
    'राणूबाईमळा': 'Ranubaimala',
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
      if (c == 'ज' && i + 2 < n && chars[i + 1] == '्' && chars[i + 2] == 'ञ') {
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
    return _englishDisplayCache[text] ??
        _remember(
          _englishDisplayCache,
          text,
          _toEnglishDisplayUncached(text),
          8192,
        );
  }

  static String _toEnglishDisplayUncached(String text) {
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

  /// Preferred canonical English -> Marathi spellings for business terms, names,
  /// surnames, and towns used on Maharashtra retail shop signboards.
  static const Map<String, String> _englishToMarathiCanonical = {
    // Connectors & abbreviations
    'and': 'आणि',
    '&': 'अँड',

    // Core business & shop terms
    'kirana': 'किराणा',
    'kirna': 'किराणा',
    'maal': 'माल',
    'mal': 'माल',
    'provision': 'प्रोव्हिजन',
    'provisions': 'प्रोव्हिजन्स',
    'store': 'स्टोअर',
    'stores': 'स्टोअर्स',
    'super': 'सुपर',
    'supermarket': 'सुपरमार्केट',
    'market': 'मार्केट',
    'mart': 'मार्ट',
    'mall': 'मॉल',
    'mini': 'मिनी',
    'mega': 'मेगा',
    'big': 'बिग',
    'trader': 'ट्रेडर',
    'traders': 'ट्रेडर्स',
    'trading': 'ट्रेडिंग',
    'general': 'जनरल',
    'generals': 'जनरल्स',
    'enterprise': 'एंटरप्रायझ',
    'enterprises': 'एंटरप्रायजेस',
    'agency': 'एजन्सी',
    'agencies': 'एजन्सीज',
    'distributor': 'डिस्ट्रीब्युटर',
    'distributors': 'डिस्ट्रीब्युटर्स',
    'supplier': 'सप्लायर',
    'suppliers': 'सप्लायर्स',
    'company': 'कंपनी',
    'co': 'कंपनी',
    'corporation': 'कॉर्पोरेशन',
    'associates': 'असोसिएट्स',
    'solutions': 'सोल्युशन्स',
    'services': 'सर्व्हिसेस',
    'shop': 'शॉप',
    'shops': 'शॉप्स',
    'shopee': 'शॉपी',
    'shoppy': 'शॉपी',
    'shoppee': 'शॉपी',
    'shopping': 'शॉपिंग',
    'variety': 'व्हरायटी',
    'varieties': 'व्हरायटीज',
    'bazar': 'बाजार',
    'bazaar': 'बाजार',
    'dairy': 'डेअरी',
    'milk': 'दूध',
    'dudh': 'दूध',
    'doodh': 'दूध',
    'bakery': 'बेकरी',
    'bakers': 'बेकर्स',
    'cake': 'केक',
    'cakes': 'केक्स',
    'sweet': 'स्वीट',
    'sweets': 'स्वीट्स',
    'farsan': 'फरसाण',
    'namkeen': 'नमकीन',
    'medical': 'मेडिकल',
    'medicals': 'मेडिकल्स',
    'medico': 'मेडिको',
    'pharmacy': 'फार्मसी',
    'pharma': 'फार्मा',
    'chemist': 'केमिस्ट',
    'chemists': 'केमिस्ट्स',
    'hotel': 'हॉटेल',
    'restaurant': 'रेस्टॉरंट',
    'cafe': 'कॅफे',
    'tea': 'टी',
    'stall': 'स्टॉल',
    'mess': 'मेस',
    'parlour': 'पार्लर',
    'misal': 'मिसळ',
    'wadewale': 'वडेवाले',
    'cold': 'कोल्ड',
    'drinks': 'ड्रिंक्स',
    'colddrinks': 'कोल्ड्रिंक्स',
    'ice': 'आईस',
    'cream': 'क्रीम',
    'icecream': 'आईस्क्रीम',
    'amul': 'अमूल',
    'national': 'नॅशनल',
    'smart': 'स्मार्ट',
    'modern': 'मॉडर्न',
    'royal': 'रॉयल',
    'quality': 'क्वालिटी',
    'new': 'न्यू',
    'navin': 'नवीन',
    'wholesale': 'होलसेल',
    'retail': 'रिटेल',
    'brothers': 'ब्रदर्स',
    'sons': 'सन्स',
    'family': 'फॅमिली',
    'daily': 'डेली',
    'needs': 'नीड्स',
    'fresh': 'फ्रेश',
    'pure': 'प्युअर',
    'food': 'फूड',
    'foods': 'फूड्स',
    'dryfruits': 'ड्रायफ्रुट्स',
    'masale': 'मसाले',
    'mills': 'मिल्स',
    'oil': 'ऑईल',
    'ghee': 'तूप',
    'sales': 'सेल्स',
    'sale': 'सेल',
    'discount': 'डिस्काउंट',
    'plus': 'प्लस',
    'care': 'केअर',
    'health': 'हेल्थ',
    'life': 'लाईफ',
    'choice': 'चॉईस',
    'prime': 'प्राईम',
    'star': 'स्टार',
    'gold': 'गोल्ड',
    'golden': 'गोल्डन',
    'silver': 'सिल्व्हर',
    'diamond': 'डायमंड',
    'friends': 'फ्रेंड्स',
    'express': 'एक्सप्रेस',
    'city': 'सिटी',
    'saracity': 'सारासिटी',
    'sara': 'सारा',
    'world': 'वर्ल्ड',
    'zone': 'झोन',
    'hub': 'हब',
    'home': 'होम',
    'house': 'हाऊस',
    'depot': 'डेपो',
    'sunrise': 'सनराईज',
    'river': 'रिव्हर',
    'nectar': 'नेक्टर',
    'urban': 'अर्बन',
    'happy': 'हॅप्पी',
    'center': 'सेंटर',
    'centre': 'सेंटर',
    'corner': 'कॉर्नर',
    'point': 'पॉईंट',
    'plaza': 'प्लाझा',
    'palace': 'पॅलेस',
    'collection': 'कलेक्शन',
    'selection': 'सिलेक्शन',
    'emporium': 'एम्पोरियम',
    'stationery': 'स्टेशनरी',
    'cosmetic': 'कॉस्मेटिक',
    'cosmetics': 'कॉस्मेटिक्स',
    'hardware': 'हार्डवेअर',
    'electrical': 'इलेक्ट्रिकल',
    'electricals': 'इलेक्ट्रिकल्स',
    'electronics': 'इलेक्ट्रॉनिक्स',
    'mobile': 'मोबाईल',
    'mobiles': 'मोबाईल्स',
    'garments': 'गार्मेंट्स',
    'fashion': 'फॅशन',
    'fancy': 'फॅन्सी',
    'footwear': 'फूटवेअर',
    'shoes': 'शूज',
    'jewellers': 'ज्वेलर्स',
    'kapad': 'कापड',
    'agro': 'ॲग्रो',
    'krishi': 'कृषी',
    'kendra': 'केंद्र',
    'bhandar': 'भांडार',
    'seva': 'सेवा',
    'sansar': 'संसार',
    'suvidha': 'सुविधा',
    'vastu': 'वस्तू',
    'vikri': 'विक्री',
    'dukan': 'दुकान',
    'bhusar': 'भुसार',
    'yard': 'यार्ड',
    'gifts': 'गिफ्ट्स',
    'gift': 'गिफ्ट',
    'toys': 'टॉईज',
    'books': 'बुक्स',
    'sports': 'स्पोर्ट्स',
    'steel': 'स्टील',
    'furniture': 'फर्निचर',
    'beauty': 'ब्युटी',
    'salon': 'सलून',
    'xerox': 'झेरॉक्स',
    'print': 'प्रिंट',
    'digital': 'डिजिटल',
    'online': 'ऑनलाईन',

    // Address & location terms
    'road': 'रोड',
    'marg': 'मार्ग',
    'chowk': 'चौक',
    'nagar': 'नगर',
    'gaon': 'गाव',
    'wadi': 'वाडी',
    'pur': 'पूर',
    'peth': 'पेठ',
    'aali': 'आळी',
    'galli': 'गल्ली',
    'colony': 'कॉलनी',
    'society': 'सोसायटी',
    'complex': 'कॉम्प्लेक्स',
    'apartment': 'अपार्टमेंट',
    'bangla': 'बंगला',
    'phata': 'फाटा',
    'naka': 'नाका',
    'stand': 'स्टँड',
    'bus': 'बस',
    'station': 'स्टेशन',
    'mandir': 'मंदिर',
    'highschool': 'हायस्कूल',
    'college': 'कॉलेज',
    'school': 'शाळा',
    'hospital': 'हॉस्पिटल',
    'bank': 'बँक',
    'main': 'मेन',
    'near': 'जवळ',
    'opposite': 'समोर',
    'opp': 'समोर',
    'behind': 'मागे',
    'beside': 'शेजारी',
    'front': 'पुढे',

    // Deities, common outlet prefixes, personal names & surnames
    'shree': 'श्री',
    'shri': 'श्री',
    'sree': 'श्री',
    'sri': 'श्री',
    'sai': 'साई',
    'saikrupa': 'साईकृपा',
    'sairam': 'साईराम',
    'sainath': 'साईनाथ',
    'om': 'ओम',
    'omkar': 'ओंकार',
    'onkar': 'ओंकार',
    'hari': 'हरी',
    'hariom': 'हरिओम',
    'ram': 'राम',
    'rama': 'रामा',
    'ramdev': 'रामदेव',
    'ramdas': 'रामदास',
    'ramkrishna': 'रामकृष्ण',
    'sitaram': 'सीताराम',
    'rajeshwar': 'राजेश्वर',
    'rameshwar': 'रामेश्वर',
    'nageshwar': 'नागेश्वर',
    'nagnath': 'नागनाथ',
    'navnath': 'नवनाथ',
    'gorakshnath': 'गोरक्षनाथ',
    'bhairavnath': 'भैरवनाथ',
    'siddheshwar': 'सिद्धेश्वर',
    'yogeshwar': 'योगेश्वर',
    'kundeshwar': 'कुंडेश्वर',
    'dnyaneshwar': 'ज्ञानेश्वर',
    'dnyanesh': 'ज्ञानेश',
    'ganesh': 'गणेश',
    'ganpati': 'गणपती',
    'gajanan': 'गजानन',
    'vinayak': 'विनायक',
    'siddhivinayak': 'सिद्धिविनायक',
    'vighnaharta': 'विघ्नहर्ता',
    'morya': 'मोरया',
    'krishna': 'कृष्णा',
    'krishnakala': 'कृष्णकला',
    'radha': 'राधा',
    'radhakrishna': 'राधाकृष्ण',
    'balaji': 'बालाजी',
    'vyankatesh': 'व्यंकटेश',
    'tirupati': 'तिरुपती',
    'hanuman': 'हनुमान',
    'maruti': 'मारुती',
    'bajrang': 'बजरंग',
    'mahadev': 'महादेव',
    'shambho': 'शंभो',
    'shivshambho': 'शिवशंभो',
    'shiv': 'शिव',
    'shivaji': 'शिवाजी',
    'sambhaji': 'संभाजी',
    'chhatrapati': 'छत्रपती',
    'chatrapati': 'छत्रपती',
    'shivam': 'शिवम',
    'shankar': 'शंकर',
    'swaraj': 'स्वराज',
    'swarajya': 'स्वराज्य',
    'datta': 'दत्त',
    'dattatray': 'दत्तात्रय',
    'dattatraya': 'दत्तात्रय',
    'dattakrupa': 'दत्तकृपा',
    'vitthal': 'विठ्ठल',
    'vithal': 'विठ्ठल',
    'vitthalkrupa': 'विठ्ठलकृपा',
    'pandurang': 'पांडुरंग',
    'rakhumai': 'रखुमाई',
    'rukmini': 'रुक्मिणी',
    'govind': 'गोविंद',
    'gopal': 'गोपाळ',
    'madhav': 'माधव',
    'keshav': 'केशव',
    'vasudev': 'वासुदेव',
    'narayan': 'नारायण',
    'krupa': 'कृपा',
    'kripa': 'कृपा',
    'mata': 'माता',
    'mauli': 'माऊली',
    'aai': 'आई',
    'aaimata': 'आईमाता',
    'laxmi': 'लक्ष्मी',
    'lakshmi': 'लक्ष्मी',
    'mahalaxmi': 'महालक्ष्मी',
    'mahalakshmi': 'महालक्ष्मी',
    'bhagyalaxmi': 'भाग्यलक्ष्मी',
    'bhagyalakshmi': 'भाग्यलक्ष्मी',
    'dhanlaxmi': 'धनलक्ष्मी',
    'rajlaxmi': 'राजलक्ष्मी',
    'bhavani': 'भवानी',
    'bhawani': 'भवानी',
    'tulja': 'तुळजा',
    'tuljai': 'तुळजाई',
    'tuljabhavani': 'तुळजाभवानी',
    'tulsi': 'तुलसी',
    'renuka': 'रेणुका',
    'kalika': 'कालिका',
    'durga': 'दुर्गा',
    'amba': 'अंबा',
    'ambika': 'अंबिका',
    'yamai': 'यमाई',
    'jogeshwari': 'जोगेश्वरी',
    'ashapuri': 'आशापुरी',
    'saptashrungi': 'सप्तशृंगी',
    'annapurna': 'अन्नपूर्णा',
    'gayatri': 'गायत्री',
    'saraswati': 'सरस्वती',
    'swami': 'स्वामी',
    'samarth': 'समर्थ',
    'swamikrupa': 'स्वामीकृपा',
    'sadguru': 'सद्गुरू',
    'guru': 'गुरु',
    'gurukrupa': 'गुरुकृपा',
    'gurudatta': 'गुरुदत्त',
    'sant': 'संत',
    'santkrupa': 'संतकृपा',
    'arihant': 'अरिहंत',
    'waghjai': 'वाघजाई',
    'vaghjai': 'वाघजाई',
    'waghai': 'वाघाई',
    'malhar': 'मल्हार',
    'mallinathji': 'मल्लिनाथजी',
    'purabji': 'पुरबजी',
    'jay': 'जय',
    'jai': 'जय',
    'shakti': 'शक्ती',
    'bhakti': 'भक्ती',
    'pragati': 'प्रगती',
    'unnati': 'उन्नती',
    'samruddhi': 'समृद्धी',
    'sankalp': 'संकल्प',
    'parivar': 'परिवार',
    'mitra': 'मित्र',
    'aapla': 'आपला',

    // Common surnames & first names
    'kalhatkar': 'कल्हाटकर',
    'deshpande': 'देशपांडे',
    'patil': 'पाटील',
    'deshmukh': 'देशमुख',
    'kulkarni': 'कुलकर्णी',
    'jadhav': 'जाधव',
    'shinde': 'शिंदे',
    'pawar': 'पवार',
    'more': 'मोरे',
    'bhosale': 'भोसले',
    'chavan': 'चव्हाण',
    'sonawane': 'सोनवणे',
    'gaikwad': 'गायकवाड',
    'mane': 'माने',
    'sawant': 'सावंत',
    'kadam': 'कदम',
    'kale': 'काळे',
    'shelke': 'शेळके',
    'chaudhary': 'चौधरी',
    'choudhary': 'चौधरी',
    'agrawal': 'अग्रवाल',
    'oswal': 'ओसवाल',
    'jain': 'जैन',
    'gupta': 'गुप्ता',
    'sharma': 'शर्मा',
    'patel': 'पटेल',
    'shah': 'शहा',
    'gandhi': 'गांधी',
    'kaveri': 'कावेरी',
    'anandi': 'आनंदी',
    'aarti': 'आरती',
    'pooja': 'पूजा',
    'meera': 'मीरा',
    'geeta': 'गीता',
    'seeta': 'सीता',
    'priya': 'प्रिया',
    'sneha': 'स्नेहा',
    'kavya': 'काव्या',
    'shruti': 'श्रुती',
    'vaishnavi': 'वैष्णवी',
    'atharva': 'अथर्व',
    'aditya': 'आदित्य',
    'akash': 'आकाश',
    'anand': 'आनंद',
    'aryan': 'आर्यन',
    'prakash': 'प्रकाश',
    'vishal': 'विशाल',
    'rahul': 'राहुल',
    'tushar': 'तुषार',
    'nilesh': 'निलेश',
    'nikhil': 'निखिल',
    'satish': 'सतीश',
    'santosh': 'संतोष',
    'pranjal': 'प्रांजल',
    'prathamesh': 'प्रथमेश',
    'vaibhav': 'वैभव',
    'yuvraj': 'युवराज',
    'yash': 'यश',
    'yashwant': 'यशवंत',
    'sahil': 'साहिल',
    'sahara': 'सहारा',
    'sangam': 'संगम',
    'shubham': 'शुभम',
    'sagar': 'सागर',
    'rohan': 'रोहन',
    'rohit': 'रोहित',
    'sachin': 'सचिन',
    'sandeep': 'संदीप',
    'sanjay': 'संजय',
    'sanket': 'संकेत',
    'saurabh': 'सौरभ',
    'siddharth': 'सिद्धार्थ',
    'sunil': 'सुनील',
    'suraj': 'सूरज',
    'suresh': 'सुरेश',
    'swapnil': 'स्वप्निल',
    'tanmay': 'तन्मय',
    'tejas': 'तेजस',
    'umesh': 'उमेश',
    'vijay': 'विजय',
    'vikas': 'विकास',
    'vikram': 'विक्रम',
    'vilas': 'विलास',
    'vinod': 'विनोद',
    'vivek': 'विवेक',
    'yogesh': 'योगेश',
    'mahesh': 'महेश',
    'manish': 'मनीष',
    'manoj': 'मनोज',
    'mayur': 'मयूर',
    'mohan': 'मोहन',
    'mukesh': 'मुकेश',
    'pankaj': 'पंकज',
    'pradeep': 'प्रदीप',
    'pramod': 'प्रमोद',
    'prasad': 'प्रसाद',
    'prashant': 'प्रशांत',
    'pravin': 'प्रवीण',
    'raj': 'राज',
    'raja': 'राजा',
    'rajesh': 'राजेश',
    'rajendra': 'राजेंद्र',
    'rakesh': 'राकेश',
    'ramesh': 'रमेश',
    'abhishek': 'अभिषेक',
    'akshay': 'अक्षय',
    'amar': 'अमर',
    'amit': 'अमित',
    'amol': 'अमोल',
    'anil': 'अनिल',
    'ankush': 'अंकुश',
    'arun': 'अरुण',
    'ashok': 'अशोक',
    'avinash': 'अविनाश',
    'chetan': 'चेतन',
    'deepak': 'दीपक',
    'dilip': 'दिलीप',
    'dinesh': 'दिनेश',
    'gaurav': 'गौरव',
    'hemant': 'हेमंत',
    'kailas': 'कैलास',
    'kiran': 'किरण',

    // Pune / Chakan / Khed towns & routes
    'chakan': 'चाकण',
    'khed': 'खेड',
    'rajgurunagar': 'राजगुरुनगर',
    'alandi': 'आळंदी',
    'bhosari': 'भोसरी',
    'pune': 'पुणे',
    'moshi': 'मोशी',
    'pimpri': 'पिंपरी',
    'chinchwad': 'चिंचवड',
    'talegaon': 'तळेगाव',
    'manchar': 'मंचर',
    'narayangaon': 'नारायणगाव',
    'wada': 'वाडा',
    'ambethan': 'आंबेठाण',
    'mahalunge': 'महाळुंगे',
    'mhalunge': 'म्हाळुंगे',
    'kharabwadi': 'खराबवाडी',
    'nanekarwadi': 'नाणेकरवाडी',
    'medankarwadi': 'मेडणकरवाडी',
    'kuruli': 'कुरुळी',
    'chimbali': 'चिंबळी',
    'wafgaon': 'वाफगाव',
    'kanersar': 'कनेरसर',
    'shikrapur': 'शिक्रापूर',
    'wagholi': 'वाघोली',
    'dehu': 'देहू',
    'dehuroad': 'देहूरोड',
    'charholi': 'चऱ्होली',
    'dighi': 'दिघी',
    'ranjangaon': 'रांजणगाव',
    'shirur': 'शिरूर',
    'hadapsar': 'हडपसर',
    'kharadi': 'खराडी',
    'wakad': 'वाकड',
    'hinjawadi': 'हिंजवडी',
    'nigdi': 'निगडी',
    'akurdi': 'आकुर्डी',
    'ravet': 'रावेत',
    'sanaswadi': 'सणसवाडी',
    'koregaon': 'कोरेगाव',
    'dhanori': 'धानोरी',
    'lohgaon': 'लोहगाव',
    'yerwada': 'येरवडा',
    'markal': 'मरकळ',
    'kalamb': 'कळंब',
    'ghodegaon': 'घोडेगाव',
    'ambegaon': 'आंबेगाव',
    'dawadi': 'दावडी',
    'nimgaon': 'निमगाव',
    'vasuli': 'वासुली',
    'nighoje': 'निघोजे',
    'moi': 'मोई',
    'chandoli': 'चांदोली',
    'padali': 'पाडळी',
    'pait': 'पाईट',
    'kadus': 'कडूस',
    'pabal': 'पाबळ',
    'kelgaon': 'केळगाव',
    'golegaon': 'गोलेगाव',
    'rohakal': 'रोहकल',
  };

  static const Map<String, String> _englishLettersMarathi = {
    'a': 'ए',
    'b': 'बी',
    'c': 'सी',
    'd': 'डी',
    'e': 'ई',
    'f': 'एफ',
    'g': 'जी',
    'h': 'एच',
    'i': 'आय',
    'j': 'जे',
    'k': 'के',
    'l': 'एल',
    'm': 'एम',
    'n': 'एन',
    'o': 'ओ',
    'p': 'पी',
    'q': 'क्यू',
    'r': 'आर',
    's': 'एस',
    't': 'टी',
    'u': 'यू',
    'v': 'व्ही',
    'w': 'डब्ल्यू',
    'x': 'एक्स',
    'y': 'वाय',
    'z': 'झी',
  };

  static Map<String, String>? _cachedEnglishToMarathiLookup;

  static Map<String, String> get _englishToMarathiLookup {
    if (_cachedEnglishToMarathiLookup != null) {
      return _cachedEnglishToMarathiLookup!;
    }
    final map = <String, String>{};
    // Seed from _displayWordMap without overriding canonical entries.
    for (final entry in _displayWordMap.entries) {
      final enKey = entry.value.trim().toLowerCase();
      if (enKey.isNotEmpty) {
        map.putIfAbsent(enKey, () => entry.key);
      }
    }
    // Canonical business/name entries always win.
    map.addAll(_englishToMarathiCanonical);
    _cachedEnglishToMarathiLookup = map;
    return map;
  }

  static String? _tryCompoundEnglishToMarathi(String lower) {
    if (lower.length < 6) return null;
    final lookup = _englishToMarathiLookup;
    for (int cut = 3; cut <= lower.length - 3; cut++) {
      final left = lower.substring(0, cut);
      final right = lower.substring(cut);
      final leftMr = lookup[left];
      final rightMr = lookup[right];
      if (leftMr != null && rightMr != null) {
        return '$leftMr$rightMr';
      }
    }
    return null;
  }

  /// Phonetic English/Hinglish -> Marathi Devanagari transliterator for words
  /// outside the canonical dictionary.
  static String _englishWordToDevanagari(String rawWord) {
    final w = rawWord.toLowerCase();
    if (w.isEmpty) return '';
    if (!RegExp(r'[a-z]').hasMatch(w)) return rawWord;

    const standaloneVowels = {
      'aa': 'आ',
      'ee': 'ई',
      'ii': 'ई',
      'oo': 'ऊ',
      'uu': 'ऊ',
      'ai': 'ऐ',
      'au': 'औ',
      'ou': 'औ',
      'ae': 'ॲ',
      'a': 'अ',
      'i': 'इ',
      'u': 'उ',
      'e': 'ए',
      'o': 'ओ',
    };

    const vowelMatras = {
      'aa': 'ा',
      'ee': 'ी',
      'ii': 'ी',
      'oo': 'ू',
      'uu': 'ू',
      'ai': 'ै',
      'au': 'ौ',
      'ou': 'ौ',
      'ae': 'ॅ',
      'a': '',
      'i': 'ि',
      'u': 'ु',
      'e': 'े',
      'o': 'ो',
    };

    // Multi-char consonants matched longest-first.
    const consonants = <MapEntry<String, String>>[
      MapEntry('ksh', 'क्ष'),
      MapEntry('dny', 'ज्ञ'),
      MapEntry('chh', 'छ'),
      MapEntry('kh', 'ख'),
      MapEntry('gh', 'घ'),
      MapEntry('ch', 'च'),
      MapEntry('jh', 'झ'),
      MapEntry('th', 'थ'),
      MapEntry('dh', 'ध'),
      MapEntry('ph', 'फ'),
      MapEntry('bh', 'भ'),
      MapEntry('sh', 'श'),
      MapEntry('zh', 'झ'),
      MapEntry('ny', 'न्य'),
      MapEntry('k', 'क'),
      MapEntry('g', 'ग'),
      MapEntry('j', 'ज'),
      MapEntry('t', 'त'),
      MapEntry('d', 'द'),
      MapEntry('n', 'न'),
      MapEntry('p', 'प'),
      MapEntry('f', 'फ'),
      MapEntry('b', 'ब'),
      MapEntry('m', 'म'),
      MapEntry('y', 'य'),
      MapEntry('r', 'र'),
      MapEntry('l', 'ल'),
      MapEntry('v', 'व'),
      MapEntry('w', 'व'),
      MapEntry('s', 'स'),
      MapEntry('h', 'ह'),
      MapEntry('c', 'क'),
      MapEntry('q', 'क'),
      MapEntry('z', 'झ'),
      MapEntry('x', 'क्स'),
    ];

    const nasalTargets = {
      'k',
      'g',
      'c',
      'j',
      't',
      'd',
      'p',
      'b',
      's',
      'h',
      'v',
      'y',
    };

    String? matchVowelAt(int idx) {
      for (final v in const [
        'aa',
        'ee',
        'ii',
        'oo',
        'uu',
        'ai',
        'au',
        'ou',
        'ae',
        'a',
        'e',
        'i',
        'o',
        'u',
      ]) {
        if (w.startsWith(v, idx)) return v;
      }
      return null;
    }

    MapEntry<String, String>? matchConsonantAt(int idx) {
      // Soft 'c' before e/i/y -> 'स'
      if (w[idx] == 'c' &&
          !w.startsWith('ch', idx) &&
          idx + 1 < w.length &&
          'eiy'.contains(w[idx + 1])) {
        return const MapEntry('c', 'स');
      }
      for (final entry in consonants) {
        if (w.startsWith(entry.key, idx)) return entry;
      }
      return null;
    }

    final out = StringBuffer();
    int i = 0;
    while (i < w.length) {
      final v = matchVowelAt(i);
      if (v != null) {
        // Standalone vowel at word start or after another vowel.
        var devV = standaloneVowels[v]!;
        // Word-final 'i' after vowel is usually 'ई' (e.g. 'sai', 'aai')
        if (v == 'i' && i + 1 == w.length && i > 0) {
          devV = 'ई';
        }
        out.write(devV);
        i += v.length;
        continue;
      }

      final c = matchConsonantAt(i);
      if (c != null) {
        final nextIdx = i + c.key.length;
        // Handle nasal anusvara ('n' or 'm' immediately followed by a consonant, not doubled)
        if ((c.key == 'n' || c.key == 'm') &&
            nextIdx < w.length &&
            w[nextIdx] != c.key &&
            nasalTargets.contains(w[nextIdx]) &&
            i > 0) {
          out.write('ं');
          i = nextIdx;
          continue;
        }
        // Collapse doubled identical consonants cleanly (e.g., 'tt', 'kk', 'ss')
        if (c.key.length == 1 &&
            nextIdx < w.length &&
            w[nextIdx] == c.key &&
            !'aeiou'.contains(c.key)) {
          // Proceed from the second letter
          i++;
          continue;
        }

        out.write(c.value);
        if (nextIdx >= w.length) {
          // Word-final consonant: implicit schwa in Marathi (no trailing halant).
          i = nextIdx;
          continue;
        }
        final nextV = matchVowelAt(nextIdx);
        if (nextV != null) {
          var matra = vowelMatras[nextV]!;
          final afterV = nextIdx + nextV.length;
          // At the very end of a multi-syllable word:
          // - 'a' usually lengthens to 'ा' (e.g., 'kirana', 'radha', 'geeta')
          // - 'i' usually uses long 'ी' (e.g., 'kaveri', 'devi', 'rani')
          // - 'u' usually uses long 'ू' (e.g., 'raju', 'nandu')
          if (afterV == w.length && i > 0) {
            if (nextV == 'a') {
              matra = 'ा';
            } else if (nextV == 'i') {
              matra = 'ी';
            } else if (nextV == 'u') {
              matra = 'ू';
            }
          }
          out.write(matra);
          i = afterV;
        } else {
          // Consonant cluster (halant), except when 'n'/'m' acts as anusvara.
          final nextC = matchConsonantAt(nextIdx);
          if (nextC != null &&
              (nextC.key == 'n' || nextC.key == 'm') &&
              nextIdx + nextC.key.length < w.length &&
              nasalTargets.contains(w[nextIdx + nextC.key.length])) {
            out.write('ं');
            i = nextIdx + nextC.key.length;
          } else {
            out.write('्');
            i = nextIdx;
          }
        }
        continue;
      }

      out.write(w[i]);
      i++;
    }
    return out.toString();
  }

  /// Converts an English / Latin shop, route, or person name into accurate
  /// Marathi Devanagari text.
  static String toMarathiTransliteration(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';
    if (hasDevanagari(trimmed)) return trimmed;

    final reverseAlias =
        _reverseExplicitDisplayNames[normalizeDisplayNameKey(trimmed)];
    if (reverseAlias != null && hasDevanagari(reverseAlias)) {
      return reverseAlias;
    }

    final lookup = _englishToMarathiLookup;
    final tokenRegex = RegExp(r"[A-Za-z0-9&']+|[^A-Za-z0-9&']+");
    final out = StringBuffer();

    for (final match in tokenRegex.allMatches(trimmed)) {
      final token = match.group(0)!;
      if (token == '&') {
        out.write(lookup['&'] ?? 'अँड');
        continue;
      }
      if (!RegExp(r'[A-Za-z]').hasMatch(token)) {
        out.write(token);
        continue;
      }

      final cleanLower = token.toLowerCase().replaceAll("'", '');
      if (lookup.containsKey(cleanLower)) {
        out.write(lookup[cleanLower]!);
        continue;
      }
      if (token.length == 1 && _englishLettersMarathi.containsKey(cleanLower)) {
        out.write(_englishLettersMarathi[cleanLower]!);
        continue;
      }
      final compound = _tryCompoundEnglishToMarathi(cleanLower);
      if (compound != null) {
        out.write(compound);
        continue;
      }
      out.write(_englishWordToDevanagari(cleanLower));
    }

    return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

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
        .replaceAll(_nonLatin, '');
  }

  /// Checks if [target] matches [query] using:
  /// 1. Direct contains (case insensitive)
  /// 2. Dictionary keyword lookup
  /// 3. Phonetic transliteration
  /// 4. Normalized phonetic fuzzy match
  static bool matches(String target, String query) {
    return prepareQuery(query).matches(target);
  }
}

/// A query can match words across name, route and bill-number fields in any
/// order. It never alters the original names or accounting identifiers.
class MarathiSearchQuery {
  final String text;
  final bool isEmpty;
  final List<_SearchToken> _tokens;

  MarathiSearchQuery._(this.text, this.isEmpty)
    : _tokens = text
          .split(' ')
          .where((t) => t.isNotEmpty)
          .map(_SearchToken.new)
          .toList();

  bool matches(String target) {
    if (isEmpty) return true;
    if (_tokens.isEmpty) return false;
    final doc = MarathiSearchHelper._document(target);
    return doc.text.contains(text) || _tokens.every(doc.matches);
  }

  bool matchesFields(Iterable<String> fields) {
    if (isEmpty) return true;
    if (_tokens.isEmpty) return false;
    final docs = fields
        .where((f) => f.isNotEmpty)
        .map(MarathiSearchHelper._document)
        .toList();
    return _tokens.every((token) => docs.any((doc) => doc.matches(token)));
  }

  /// Lower is more relevant: exact name/code, prefix, phrase, then word matches.
  int? rankFields(Iterable<String> fields) {
    if (isEmpty) return 0;
    if (_tokens.isEmpty) return null;
    final docs = fields
        .where((f) => f.isNotEmpty)
        .map(MarathiSearchHelper._document)
        .toList();
    if (docs.any((d) => d.names.any((w) => w == text))) return 0;
    if (docs.any((d) => d.names.any((w) => w.startsWith(text)))) return 1;
    if (docs.any((d) => d.names.any((w) => w.contains(text)))) return 2;
    return _tokens.every((t) => docs.any((d) => d.matches(t))) ? 3 : null;
  }
}

class _SearchToken {
  final String text;
  final List<String> normalized;
  _SearchToken(this.text)
    : normalized = {
        MarathiSearchHelper.normalize(text),
        if (MarathiSearchHelper.hasDevanagari(text)) ...[
          MarathiSearchHelper.normalize(
            MarathiSearchHelper.toLatinPhonetic(text),
          ),
          MarathiSearchHelper.normalize(
            MarathiSearchHelper.toEnglishDisplay(text),
          ),
        ],
      }.where((t) => t.isNotEmpty).toList();
}

class _SearchDocument {
  final String text;
  final List<String> words;
  final List<String> normalized;
  final List<String> names;
  const _SearchDocument(this.text, this.words, this.normalized, this.names);

  bool matches(_SearchToken token) =>
      words.any((w) => w.contains(token.text)) ||
      token.normalized.any((q) => normalized.any((w) => w.contains(q)));
}

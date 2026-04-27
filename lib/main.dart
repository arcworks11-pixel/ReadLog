import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import 'dart:io' show Platform, File;
import 'dart:convert';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as path;
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

enum BookFilter { all, reading, finished }

enum SortType { added, updatedLast, progressAsc, title }

enum StatsPeriod { week, month, all }

void main() async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  final prefs = await SharedPreferences.getInstance();
  FlutterNativeSplash.remove();

  final bool isFirst = prefs.getBool('first_launch') ?? true;

  runApp(
    ChangeNotifierProvider(
      create: (context) => BookProvider(prefs),
      child: ReadingApp(showTutorial: isFirst),
    ),
  );
}

// --- Data Models ---
class ReadingLog {
  String content;
  DateTime createdAt;
  int? pageAt;
  List<String> tags;
  ReadingLog({
    required this.content,
    required this.createdAt,
    this.pageAt,
    List<String>? tags,
  }) : tags = tags ?? [];

  Map<String, dynamic> toJson() => {
    'content': content,
    'createdAt': createdAt.toIso8601String(),
    'pageAt': pageAt,
    'tags': tags,
  };
  factory ReadingLog.fromJson(Map<String, dynamic> json) => ReadingLog(
    content: json['content'],
    createdAt: DateTime.parse(json['createdAt']),
    pageAt: json['pageAt'],
    tags: List<String>.from(json['tags'] ?? []),
  );
}

class DailyRecord {
  final DateTime date;
  final int pagesRead;
  final Duration duration;
  final String bookTitle;
  DailyRecord(this.date, this.pagesRead, this.duration, {this.bookTitle = ""});

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'pagesRead': pagesRead,
    'duration': duration.inSeconds,
    'bookTitle': bookTitle,
  };
  factory DailyRecord.fromJson(Map<String, dynamic> json) => DailyRecord(
    DateTime.parse(json['date']),
    json['pagesRead'],
    Duration(seconds: json['duration']),
    bookTitle: json['bookTitle'] ?? "",
  );
}

class CustomTag {
  String label;
  Color color;
  CustomTag({required this.label, this.color = Colors.blueGrey});

  Map<String, dynamic> toJson() => {'label': label, 'color': color.value};
  factory CustomTag.fromJson(Map<String, dynamic> json) =>
      CustomTag(label: json['label'], color: Color(json['color']));
}

class Book {
  final String id;
  String title, author, publisher, publishDate, translator, startDate, endDate;
  Color coverColor;
  String? coverImagePath;
  bool showTitleOnCover = true, isVerticalTitle = false;
  String synopsis = "", impression = "", selectedGenre = "";
  List<String> selectedEmotions = [];
  List<ReadingLog> sessionLogs = [];
  int totalPages = 0, lastReadPage = 0;
  bool isFinished = false;
  List<DailyRecord> history = [];

  Book({
    required this.id,
    required this.title,
    required this.author,
    required this.coverColor,
    this.publisher = "",
    this.publishDate = "",
    this.translator = "",
    this.startDate = "",
    this.endDate = "",
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'publisher': publisher,
    'publishDate': publishDate,
    'translator': translator,
    'startDate': startDate,
    'endDate': endDate,
    'coverColor': coverColor.value,
    'coverImagePath': coverImagePath,
    'showTitleOnCover': showTitleOnCover,
    'isVerticalTitle': isVerticalTitle,
    'synopsis': synopsis,
    'impression': impression,
    'selectedGenre': selectedGenre,
    'selectedEmotions': selectedEmotions,
    'totalPages': totalPages,
    'lastReadPage': lastReadPage,
    'isFinished': isFinished,
    'sessionLogs': sessionLogs.map((e) => e.toJson()).toList(),
    'history': history.map((e) => e.toJson()).toList(),
  };

  factory Book.fromJson(Map<String, dynamic> json) {
    final b = Book(
      id: json['id'],
      title: json['title'],
      author: json['author'],
      coverColor: json['coverColor'] != null
          ? Color(json['coverColor'])
          : const Color(0xFF2D4030),
      publisher: json['publisher'] ?? "",
      publishDate: json['publishDate'] ?? "",
      translator: json['translator'] ?? "",
      startDate: json['startDate'] ?? "",
      endDate: json['endDate'] ?? "",
    );
    b.coverImagePath = json['coverImagePath'];
    b.showTitleOnCover = json['showTitleOnCover'] ?? true;
    b.isVerticalTitle = json['isVerticalTitle'] ?? false;
    b.synopsis = json['synopsis'] ?? "";
    b.impression = json['impression'] ?? "";
    b.selectedGenre = json['selectedGenre'] ?? "";
    b.selectedEmotions = List<String>.from(json['selectedEmotions'] ?? []);
    b.totalPages = json['totalPages'] ?? 0;
    b.lastReadPage = json['lastReadPage'] ?? 0;
    b.isFinished = json['isFinished'] ?? false;
    if (json['sessionLogs'] != null) {
      b.sessionLogs = (json['sessionLogs'] as List)
          .map((e) => ReadingLog.fromJson(e))
          .toList();
    }
    if (json['history'] != null) {
      b.history = (json['history'] as List)
          .map((e) => DailyRecord.fromJson(e))
          .toList();
    }
    return b;
  }

  double get progress =>
      totalPages > 0 ? (lastReadPage / totalPages).clamp(0.0, 1.0) : 0.0;
  double get avgSpeed {
    if (history.isEmpty) return 0.0;
    int totalP = history.fold(0, (sum, h) => sum + h.pagesRead);
    int totalM = history.fold(0, (sum, h) => sum + h.duration.inMinutes);
    return totalM > 0 ? totalP / totalM : 0.0;
  }

  int get estDaysToFinish {
    if (avgSpeed <= 0 || totalPages <= lastReadPage) return 0;
    final remainingPages = totalPages - lastReadPage;
    final avgPagesPerDay = history.isEmpty
        ? 20
        : (history.fold(0, (sum, h) => sum + h.pagesRead) / history.length);
    return (remainingPages / (avgPagesPerDay > 0 ? avgPagesPerDay : 1)).ceil();
  }
}

class BookProvider extends ChangeNotifier {
  final SharedPreferences prefs;

  List<Book> books = [];
  List<String> masterGenres = [];
  List<CustomTag> masterEmotions = [];
  String locale = 'ja';

  BookProvider(this.prefs) {
    _initLocale();
    _loadData();
  }

  void _initLocale() {
    final savedLocale = prefs.getString('app_locale');
    if (savedLocale != null) {
      locale = savedLocale;
    } else {
      try {
        String sysName = 'ja';
        if (kIsWeb) {
          sysName =
              WidgetsBinding.instance.platformDispatcher.locale.languageCode;
        } else {
          sysName = Platform.localeName.toLowerCase();
        }

        if (sysName.contains('ja')) {
          locale = 'ja';
        } else if (sysName.contains('en')) {
          locale = 'en';
        } else {
          locale = 'ja';
        }
      } catch (_) {
        locale = 'ja';
      }
    }
  }

  bool get isManualLocale => prefs.containsKey('app_locale');

  void _loadData() {
    try {
      final dBooks = prefs.getString('books_data');
      if (dBooks != null) {
        books = (jsonDecode(dBooks) as List)
            .map((e) => Book.fromJson(e))
            .toList();
      } else {
        books = [
          Book(
            id: '1',
            title: '吾輩は猫である',
            author: '夏目漱石',
            coverColor: const Color(0xFF2D4030),
          ),
        ];
      }

      final dGenres = prefs.getString('genres_data');
      if (dGenres != null) {
        masterGenres = List<String>.from(jsonDecode(dGenres));
      } else {
        masterGenres = ["小説", "学術書", "エッセイ", "漫画"];
      }

      final dEmotions = prefs.getString('emotions_data');
      if (dEmotions != null) {
        masterEmotions = (jsonDecode(dEmotions) as List)
            .map((e) => CustomTag.fromJson(e))
            .toList();
      } else {
        masterEmotions = [
          CustomTag(label: "ワクワク", color: Colors.orange),
          CustomTag(label: "感動", color: Colors.redAccent),
          CustomTag(label: "切ない", color: Colors.blueGrey),
        ];
      }
    } catch (e) {
      final isJa = locale == 'ja';
      books = [
        Book(
          id: '1',
          title: isJa ? '吾輩は猫である' : 'I Am a Cat',
          author: isJa ? '夏目漱石' : 'Natsume Soseki',
          coverColor: const Color(0xFF2D4030),
        ),
      ];
      masterGenres = isJa
          ? ["小説", "学術書", "エッセイ", "漫画"]
          : ["Fiction", "Academic", "Essay", "Manga"];
      masterEmotions = isJa
          ? [
              CustomTag(label: "ワクワク", color: Colors.orange),
              CustomTag(label: "感動", color: Colors.redAccent),
              CustomTag(label: "切ない", color: Colors.blueGrey),
            ]
          : [
              CustomTag(label: "Exciting", color: Colors.orange),
              CustomTag(label: "Touching", color: Colors.redAccent),
              CustomTag(label: "Sentimental", color: Colors.blueGrey),
            ];
    }
  }

  void _saveData() {
    prefs.setString(
      'books_data',
      jsonEncode(books.map((e) => e.toJson()).toList()),
    );
    prefs.setString('genres_data', jsonEncode(masterGenres));
    prefs.setString(
      'emotions_data',
      jsonEncode(masterEmotions.map((e) => e.toJson()).toList()),
    );
  }

  void update() {
    _saveData();
    notifyListeners();
  }

  void setLocale(String lang) {
    locale = lang;
    prefs.setString('app_locale', lang);
    notifyListeners();
  }

  void addBook(String t, String a) {
    books.add(
      Book(
        id: DateTime.now().toString(),
        title: t,
        author: a,
        coverColor: const Color(0xFF4E342E),
      ),
    );
    update();
  }

  void removeBook(String id) {
    books.removeWhere((b) => b.id == id);
    update();
  }

  int get globalTotalPages => books.fold(0, (sum, b) => sum + b.lastReadPage);
  int get globalTotalMinutes => books.fold(
    0,
    (sum, b) => sum + b.history.fold(0, (s, h) => s + h.duration.inMinutes),
  );
  int get globalFinishedCount => books.where((b) => b.isFinished).length;

  void importData(String jsonStr) {
    try {
      final data = jsonDecode(jsonStr);
      if (data['books'] != null) {
        books = (data['books'] as List).map((e) => Book.fromJson(e)).toList();
      }
      if (data['genres'] != null) {
        masterGenres = List<String>.from(data['genres']);
      }
      if (data['emotions'] != null) {
        masterEmotions = (data['emotions'] as List)
            .map((e) => CustomTag.fromJson(e))
            .toList();
      }
      update();
    } catch (e) {
      debugPrint("Import Error: $e");
    }
  }

  String exportData() {
    return jsonEncode({
      'books': books.map((e) => e.toJson()).toList(),
      'genres': masterGenres,
      'emotions': masterEmotions.map((e) => e.toJson()).toList(),
    });
  }

  double get avgDaysToFinish {
    final finished = books
        .where((b) => b.isFinished && b.history.isNotEmpty)
        .toList();
    if (finished.isEmpty) return 0;
    return finished.fold(
          0.0,
          (sum, b) =>
              sum +
              b.history.last.date.difference(b.history.first.date).inDays +
              1,
        ) /
        finished.length;
  }

  int get currentStreak {
    final allDates = books
        .expand((b) => b.history)
        .map((h) => DateTime(h.date.year, h.date.month, h.date.day))
        .toSet()
        .toList();
    if (allDates.isEmpty) return 0;
    allDates.sort((a, b) => b.compareTo(a));
    int streak = 0;
    DateTime checkDate = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    if (allDates.first != checkDate &&
        allDates.first != checkDate.subtract(const Duration(days: 1))) {
      return 0;
    }
    for (var date in allDates) {
      if (date == checkDate ||
          date == checkDate.subtract(const Duration(days: 1))) {
        if (date == checkDate) streak++;
        checkDate = date.subtract(const Duration(days: 1));
      } else {
        break;
      }
    }
    return streak;
  }
}

// --- Global Helpers ---
class L10n {
  static String get(String key, String lang) {
    return _data[lang]?[key] ?? _data['en']?[key] ?? key;
  }

  static const Map<String, Map<String, String>> _data = {
    'ja': {
      'shelf_title': 'MY LIBRARY',
      'search_hint': 'タイトルや著者で検索...',
      'settings': 'SETTINGS',
      'guide': '使い方ガイド',
      'guide_content':
          '【ReadLogへようこそ】\nこのアプリは、あなたの読書を「計測」し「記録」することで、本との静かな対話をサポートします。\n\n・本をタップ：詳細の確認や読書ログの記入\n・本を長押し：本を削除\n・右上の虫眼鏡：登録した本の検索\n・右上の設定：多言語切り替えやバックアップ\n・右下の＋：新しい本を棚に追加\n\n※データはあなたのブラウザ（デバイス）内に安全に保存されます。',
      'add_book': '本を追加',
      'search_add': '本を検索して追加',
      'search_add_sub': 'タイトルやISBNから検索',
      'manual_add': '手動で入力',
      'manual_add_sub': 'タイトルなどを自分で入力',
      'manual_add_title': '手動で追加',
      'title': 'タイトル',
      'author': '著者',
      'add': '追加',
      'added_msg': '「{}」を追加しました',
      'empty_shelf': '本棚が空っぽです\n右下の「＋」から本を追加しましょう',
      'no_match': '条件に一致する本がありません',
      'sort_added': '追加順',
      'sort_recent': '最近読んだ順',
      'sort_progress': '進捗率が高い順',
      'sort_title': 'タイトル順',
      'filter_all': 'すべて',
      'filter_reading': '読書中',
      'filter_finished': '読了',
      'language': '言語 (Language)',
      'japanese': '日本語',
      'english': 'English',
      'stats_period': 'PERIOD SELECT',
      'stats_pages': 'Period Pages',
      'stats_avg': 'Daily Avg',
      'stats_days': 'Avg Days/Book',
      'stats_streak': 'Streak',
      'stats_progress': 'PAGE PROGRESS (ALL BOOKS)',
      'stats_genre': 'GENRE BALANCE',
      'settings_app_info': 'アプリ情報',
      'settings_about':
          'ReadLogは、日々の読書を「計測」し、心に残った言葉を「記録」するための、ミニマリストな読書支援ツールです。SNSのような外部への公開機能はなく、あなたと本だけの静かな時間を大切にします。データはすべてお使いのブラウザにのみ保存されます。',
      'settings_tutorial': '使いかたガイド',
      'settings_privacy': 'プライバシーとデータ',
      'settings_data_mgmt': 'データ管理',
      'settings_delete_all': 'すべてのデータを削除',
      'settings_delete_all_sub': '本棚・記録がすべて消えます',
      'settings_backup': 'バックアップ',
      'settings_export': 'データをエクスポート',
      'settings_export_sub': '記録をファイルとして保存・共有します',
      'settings_import': 'データをインポート',
      'settings_import_sub': 'バックアップファイルから復元します',
      'details_help':
          '読書ノート画面です。\n\n・読書中の記録（メモ）が時系列で表示されます。\n・右上のペン：本の情報や表紙を編集',
      'data_help':
          '統計画面です。\n\n・読書の速度や完了予定日、進捗グラフを確認できます。\n・「手動で記録を追加」：タイマーを使わずに読んだページを記録できます。',
      'note_tab': 'NOTE',
      'data_tab': 'DATA',
      'basic_info': 'BASIC INFO',
      'genre': 'GENRE',
      'emotions': 'EMOTIONS',
      'synopsis': 'SYNOPSIS',
      'thoughts': 'THOUGHTS',
      'session_logs': 'SESSION LOGS',
      'edit_basic': '基本情報',
      'edit_title': 'タイトル',
      'edit_author': '著者',
      'edit_trans': '翻訳',
      'edit_pub': '出版社',
      'edit_date': '出版日',
      'edit_pages': '総ページ数',
      'edit_start': '読みを開始した日',
      'edit_end': '読み終わった日',
      'edit_finished': '読了',
      'cover_settings': '表紙設定',
      'show_title': 'タイトル表示',
      'vertical_title': '縦書き',
      'select_photo': '写真を選択',
      'select_color': '表紙カラー選択',
      'resume': '再開',
      'finish': '終了',
      'pause': '停止',
      'memo_add': 'メモ追加',
      'reading_log': '読書記録',
      'version': 'バージョン',
      'save': '保存',
      'cancel': 'キャンセル',
      'delete': '削除',
      'clear_all': '全データの削除',
      'clear_all_confirm': 'すべての本と記録データが永久に削除されます。\nこの操作は取り消せません。',
      'discard': '破棄',
      'current_page': '現在のページ',
      'no_page_input': 'ページ数を記録しない',
      'measuring_help':
          '読書計測画面です。\n\n・中央：読書時間\n・停止：計測を一時停止、または終了(STOP)できます\n・メモ追加：現在の経過時間に合わせてメモを残せます',
      'tutorial_welcome': 'ようこそ、ReadLogへ',
      'tutorial_welcome_desc':
          'ReadLogは「計測」と「記録」を通じて、読書という体験をより深く、心に長く留めるためのツールです。',
      'tutorial_add': '本棚に並べる',
      'tutorial_add_desc': 'まずは右下の「＋」ボタンから、今読んでいる本や、これから読み始めてみたい本を登録しましょう。',
      'tutorial_measure': '読書を計測する',
      'tutorial_measure_desc':
          '本をタップして「計測スタート」を押すと、あなたの読書時間を記録できます。一時停止やメモの追加も可能です。',
      'tutorial_stats': '統計を見る',
      'tutorial_stats_desc':
          '本ごとの詳細や、全体のレポートから読書の習慣を確認できます。ページ数や時間の推移をグラフで楽しみましょう。',
      'tutorial_start': 'はじめる',
      'tutorial_next': '次へ',
    },
    'en': {
      'shelf_title': 'MY LIBRARY',
      'search_hint': 'Search by title or author...',
      'settings': 'SETTINGS',
      'guide': 'Usage Guide',
      'guide_content':
          'This is your bookshelf.\n\n・Tap a book: View details & notes\n・Long press: Delete book\n・Magnifier: Search books\n・Settings: App settings\n・Bottom right +: Add new book',
      'add_book': 'Add Book',
      'search_add': 'Search and Add',
      'search_add_sub': 'Search by title or ISBN',
      'manual_add': 'Manual Entry',
      'manual_add_sub': 'Enter details manually',
      'manual_add_title': 'Add Manually',
      'title': 'Title',
      'author': 'Author',
      'add': 'Add',
      'added_msg': 'Added "{}"',
      'empty_shelf': 'Bookshelf is empty.\nAdd a book from the "+" button.',
      'no_match': 'No books match the criteria.',
      'sort_added': 'Date Added',
      'sort_recent': 'Recently Read',
      'sort_progress': 'Highest Progress',
      'sort_title': 'Title',
      'filter_all': 'All',
      'filter_reading': 'Reading',
      'filter_finished': 'Finished',
      'language': 'Language (言語)',
      'japanese': 'Japanese',
      'english': 'English',
      'stats_period': 'PERIOD SELECT',
      'stats_pages': 'Period Pages',
      'stats_avg': 'Daily Avg',
      'stats_days': 'Avg Days/Book',
      'stats_streak': 'Streak',
      'stats_progress': 'PAGE PROGRESS (ALL BOOKS)',
      'stats_genre': 'GENRE BALANCE',
      'settings_app_info': 'App Info',
      'settings_about':
          'ReadLog is a tool to record your reading experience deeply and quietly. It supports your dialogue with books through measurement and recording.',
      'settings_tutorial': 'Usage Guide',
      'settings_privacy': 'Privacy Policy',
      'settings_data_mgmt': 'Data Management',
      'settings_delete_all': 'Clear All Data',
      'settings_delete_all_sub': 'All books and records will be deleted',
      'settings_backup': 'Backup',
      'settings_export': 'Export Data',
      'settings_export_sub': 'Save or share records as a file',
      'settings_import': 'Import Data',
      'settings_import_sub': 'Restore from a backup file',
      'details_help':
          'Reading note screen.\n\n・View your reading logs chronologically.\n・Pencil icon: Edit book info or cover.',
      'data_help':
          'Data screen.\n\n・Check reading speed, estimated finish date, and progress.\n・"Add Record Manually": Log pages WITHOUT a timer.',
      'note_tab': 'NOTE',
      'data_tab': 'DATA',
      'basic_info': 'BASIC INFO',
      'genre': 'GENRE',
      'emotions': 'EMOTIONS',
      'synopsis': 'SYNOPSIS',
      'thoughts': 'THOUGHTS',
      'session_logs': 'SESSION LOGS',
      'edit_basic': 'Basic Info',
      'edit_title': 'Title',
      'edit_author': 'Author',
      'edit_trans': 'Translator',
      'edit_pub': 'Publisher',
      'edit_date': 'Publish Date',
      'edit_pages': 'Total Pages',
      'edit_start': 'Reading Start Date',
      'edit_end': 'Reading End Date',
      'edit_finished': 'Is Finished?',
      'cover_settings': 'Cover Settings',
      'show_title': 'Show Title',
      'vertical_title': 'Vertical Text',
      'select_photo': 'Select Photo',
      'select_color': 'Select Cover Color',
      'resume': 'Resume',
      'finish': 'Finish',
      'pause': 'Pause',
      'memo_add': 'Add Memo',
      'reading_log': 'Reading Log',
      'version': 'Version',
      'save': 'Save',
      'cancel': 'Cancel',
      'delete': 'Delete',
      'clear_all': 'Clear All Data',
      'clear_all_confirm':
          'All books and recording data will be permanently deleted.\nThis operation cannot be undone.',
      'discard': 'Discard',
      'current_page': 'Current Page',
      'no_page_input': 'Do not record page number',
      'measuring_help':
          'This is the measuring screen.\n\n・Center: Reading time\n・Pause: Pause or finish (STOP)\n・Add Memo: Leave a memo at the current time',
      'tutorial_welcome': 'Welcome to ReadLog',
      'tutorial_welcome_desc':
          'ReadLog is an app that supports your reading through "measurement" and "recording".',
      'tutorial_add': 'Add a Book',
      'tutorial_add_desc':
          'First, register the book you are reading from the "+" button at the bottom right. Just enter the title and author and you\'re ready.',
      'tutorial_measure': 'Measure Reading',
      'tutorial_measure_desc':
          'Tap a book and press "Start Measuring" to record your reading time. Pausing and adding memos are also possible.',
      'tutorial_stats': 'See Statistics',
      'tutorial_stats_desc':
          'Check your reading habits from the details for each book or the overall report. Enjoy observing your progress through graphs.',
      'tutorial_start': 'Get Started',
      'tutorial_next': 'Next',
    },
  };
}

void _showHelp(BuildContext context, String text, [String? lang]) {
  final locale = lang ?? 'ja';
  showDialog(
    context: context,
    builder: (c) => AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.info_outline, color: Colors.brown),
          const SizedBox(width: 8),
          Text(L10n.get('guide', locale)),
        ],
      ),
      content: Text(text, style: const TextStyle(height: 1.6)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(L10n.get('cancel', locale)),
        ),
      ],
    ),
  );
}

class ReadingApp extends StatelessWidget {
  final bool showTutorial;
  const ReadingApp({super.key, this.showTutorial = false});

  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context);
    return MaterialApp(
      title: 'ReadLog',
      debugShowCheckedModeBanner: false,
      locale: p.isManualLocale ? Locale(p.locale) : null,
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFF1E1C1A),
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.brown,
          primary: Colors.brown,
        ),
      ),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('ja', 'JP'),
        Locale('en', 'US'),
        Locale('ja'),
        Locale('en'),
      ],
      home: showTutorial ? const TutorialScreen() : const BookShelfScreen(),
    );
  }
}

class BookShelfScreen extends StatefulWidget {
  const BookShelfScreen({super.key});
  @override
  State<BookShelfScreen> createState() => _BookShelfScreenState();
}

class _BookShelfScreenState extends State<BookShelfScreen> {
  BookFilter _filter = BookFilter.all;
  SortType _sortType = SortType.added;
  bool _isSearching = false;
  String _searchQuery = "";
  final TextEditingController _searchCtrl = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context);
    List<Book> filtered = p.books.where((b) {
      bool matchesFilter = true;
      if (_filter == BookFilter.reading) {
        matchesFilter = !b.isFinished;
      } else if (_filter == BookFilter.finished) {
        matchesFilter = b.isFinished;
      }

      bool matchesSearch = true;
      if (_searchQuery.isNotEmpty) {
        matchesSearch =
            b.title.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            b.author.toLowerCase().contains(_searchQuery.toLowerCase());
      }
      return matchesFilter && matchesSearch;
    }).toList();

    // Sort logic
    filtered.sort((a, b) {
      switch (_sortType) {
        case SortType.updatedLast:
          final aLast = a.history.isNotEmpty
              ? a.history.last.date
              : DateTime(2000);
          final bLast = b.history.isNotEmpty
              ? b.history.last.date
              : DateTime(2000);
          return bLast.compareTo(aLast); // 最新更新が上
        case SortType.progressAsc:
          return b.progress.compareTo(a.progress); // 進捗の高いもの順
        case SortType.title:
          return a.title.compareTo(b.title); // タイトルのあいうえお順
        case SortType.added:
          return 0; // そのまま（追加した順）
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                controller: _searchCtrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: InputDecoration(
                  hintText: L10n.get('search_hint', p.locale),
                  hintStyle: const TextStyle(
                    color: Colors.white24,
                    fontSize: 12,
                  ),
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
              )
            : Text(
                L10n.get('shelf_title', p.locale),
                style: const TextStyle(
                  color: Color(0xFFD4CFC9),
                  letterSpacing: 4,
                  fontSize: 14,
                ),
              ),
        backgroundColor: Colors.transparent,
        actions: [
          if (!_isSearching) ...[
            IconButton(
              icon: const Icon(Icons.info_outline, color: Colors.white70),
              onPressed: () =>
                  _showHelp(context, L10n.get('guide_content', p.locale)),
            ),
            IconButton(
              icon: const Icon(Icons.settings_outlined, color: Colors.white70),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
          ],
          IconButton(
            icon: Icon(
              _isSearching ? Icons.close : Icons.search,
              color: Colors.white70,
            ),
            onPressed: () {
              setState(() {
                if (_isSearching) {
                  _isSearching = false;
                  _searchQuery = "";
                  _searchCtrl.clear();
                } else {
                  _isSearching = true;
                }
              });
            },
          ),
          PopupMenuButton<SortType>(
            icon: const Icon(Icons.sort, color: Colors.white70),
            onSelected: (s) => setState(() => _sortType = s),
            itemBuilder: (c) => [
              PopupMenuItem(
                value: SortType.added,
                child: Text(L10n.get('sort_added', p.locale)),
              ),
              PopupMenuItem(
                value: SortType.updatedLast,
                child: Text(L10n.get('sort_recent', p.locale)),
              ),
              PopupMenuItem(
                value: SortType.progressAsc,
                child: Text(L10n.get('sort_progress', p.locale)),
              ),
              PopupMenuItem(
                value: SortType.title,
                child: Text(L10n.get('sort_title', p.locale)),
              ),
            ],
          ),
          PopupMenuButton<BookFilter>(
            icon: const Icon(Icons.filter_list, color: Colors.white70),
            onSelected: (f) => setState(() => _filter = f),
            itemBuilder: (c) => [
              PopupMenuItem(
                value: BookFilter.all,
                child: Text(L10n.get('filter_all', p.locale)),
              ),
              PopupMenuItem(
                value: BookFilter.reading,
                child: Text(L10n.get('filter_reading', p.locale)),
              ),
              PopupMenuItem(
                value: BookFilter.finished,
                child: Text(L10n.get('filter_finished', p.locale)),
              ),
            ],
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _DashboardWidget(p: p)),
          filtered.isEmpty
              ? SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.library_books_outlined,
                          size: 64,
                          color: Colors.white.withOpacity(0.1),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _filter == BookFilter.all
                              ? L10n.get('empty_shelf', p.locale)
                              : L10n.get('no_match', p.locale),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.3),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : SliverPadding(
                  padding: const EdgeInsets.all(24),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 180, // 1冊の最大幅
                          childAspectRatio: 0.65, // 少し縦長に調整
                          crossAxisSpacing: 24,
                          mainAxisSpacing: 32,
                        ),
                    delegate: SliverChildBuilderDelegate(
                      (c, i) => _BookCover(
                        book: filtered[i],
                        sizeMultiplier: 1.0,
                        isShelf: true,
                      ),
                      childCount: filtered.length,
                    ),
                  ),
                ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddDialog(context, p),
        backgroundColor: Colors.brown,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  void _showAddDialog(BuildContext context, BookProvider p) {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L10n.get('add_book', p.locale)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.search, color: Colors.brown),
              title: Text(L10n.get('search_add', p.locale)),
              subtitle: Text(L10n.get('search_add_sub', p.locale)),
              onTap: () {
                Navigator.pop(c);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const BookSearchScreen()),
                );
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.edit_note, color: Colors.grey),
              title: Text(L10n.get('manual_add', p.locale)),
              subtitle: Text(L10n.get('manual_add_sub', p.locale)),
              onTap: () {
                Navigator.pop(c);
                _showManualAddEntryDialog(context, p);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showManualAddEntryDialog(BuildContext context, BookProvider p) {
    final t = TextEditingController(), a = TextEditingController();
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L10n.get('manual_add_title', p.locale)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: t,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: L10n.get('title', p.locale),
              ),
            ),
            TextField(
              controller: a,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (t.text.isNotEmpty) p.addBook(t.text, a.text);
                Navigator.pop(c);
              },
              decoration: InputDecoration(
                labelText: L10n.get('author', p.locale),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              if (t.text.isNotEmpty) {
                p.addBook(t.text, a.text);
                HapticFeedback.lightImpact();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      L10n.get(
                        'added_msg',
                        p.locale,
                      ).replaceFirst('{}', t.text),
                    ),
                    backgroundColor: Colors.brown[800],
                  ),
                );
              }
              Navigator.pop(c);
            },
            child: Text(L10n.get('add', p.locale)),
          ),
        ],
      ),
    );
  }
}

// --- Book Search Screen ---
class BookSearchScreen extends StatefulWidget {
  const BookSearchScreen({super.key});
  @override
  State<BookSearchScreen> createState() => _BookSearchScreenState();
}

class _BookSearchScreenState extends State<BookSearchScreen> {
  final TextEditingController _ctrl = TextEditingController();
  List<dynamic> _results = [];
  bool _isLoading = false;

  Future<void> _search() async {
    if (_ctrl.text.isEmpty) return;
    setState(() => _isLoading = true);
    try {
      final url = Uri.parse(
        "https://www.googleapis.com/books/v1/volumes?q=${Uri.encodeComponent(_ctrl.text)}&maxResults=20",
      );
      final resp = await http.get(url);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (!mounted) return;
        setState(() => _results = data['items'] ?? []);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("検索中にエラーが発生しました")));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _addFromSearch(dynamic item) async {
    final volumeInfo = item['volumeInfo'];
    final title = volumeInfo['title'] ?? "無題";
    final authors = (volumeInfo['authors'] as List?)?.join(', ') ?? "不明";
    final pageCount = volumeInfo['pageCount'] ?? 0;
    final thumbnail = volumeInfo['imageLinks']?['thumbnail'];

    final pProvider = Provider.of<BookProvider>(context, listen: false);
    final book = Book(
      id: DateTime.now().toString(),
      title: title,
      author: authors,
      coverColor: const Color(0xFF4E342E),
    );
    book.totalPages = pageCount;

    if (thumbnail != null) {
      if (kIsWeb) {
        // Webでは画像をローカルに保存せずURLをそのまま使う
        book.coverImagePath = thumbnail.replaceFirst("http:", "https:");
      } else {
        try {
          final imgResp = await http.get(
            Uri.parse(thumbnail.replaceFirst("http:", "https:")),
          );
          if (imgResp.statusCode == 200) {
            final appDir = await getApplicationDocumentsDirectory();
            final fileName = "cover_${book.id}.jpg";
            final file = File("${appDir.path}/$fileName");
            await file.writeAsBytes(imgResp.bodyBytes);
            book.coverImagePath = file.path;
          }
        } catch (e) {
          debugPrint("Cover download error: $e");
        }
      }
    }

    pProvider.books.add(book);
    pProvider.update();
    if (!mounted) return;
    Navigator.pop(context);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text("「$title」を追加しました")));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1C1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2723),
        iconTheme: const IconThemeData(color: Colors.white70),
        title: TextField(
          controller: _ctrl,
          keyboardType: TextInputType.text,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(
            hintText: Provider.of<BookProvider>(context).locale == 'ja'
                ? "タイトル、著者、ISBNで検索..."
                : "Search by title, author, or ISBN...",
            hintStyle: const TextStyle(color: Colors.white24, fontSize: 12),
            border: InputBorder.none,
          ),
          onSubmitted: (_) => _search(),
        ),
        actions: [
          IconButton(icon: const Icon(Icons.search), onPressed: _search),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Colors.brown))
          : ListView.builder(
              itemCount: _results.length,
              itemBuilder: (c, i) {
                final item = _results[i];
                final info = item['volumeInfo'];
                final thumb = info['imageLinks']?['thumbnail'];
                return ListTile(
                  leading: thumb != null
                      ? Image.network(thumb, width: 40, fit: BoxFit.cover)
                      : const Icon(Icons.book, color: Colors.white24),
                  title: Text(
                    info['title'] ?? "",
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: Text(
                    (info['authors'] as List?)?.join(', ') ?? "",
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                  onTap: () => _addFromSearch(item),
                );
              },
            ),
    );
  }
}

// --- Settings Screen ---
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _version = '';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      setState(() => _version = '${info.version} (${info.buildNumber})');
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context, listen: false);
    return Scaffold(
      backgroundColor: const Color(0xFF1E1C1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2723),
        iconTheme: const IconThemeData(color: Colors.white70),
        title: const Text(
          'SETTINGS',
          style: TextStyle(
            color: Color(0xFFD4CFC9),
            fontSize: 14,
            letterSpacing: 4,
          ),
        ),
      ),
      body: ListView(
        children: [
          // --- About section ---
          const _SettingsSectionHeader('ABOUT'),
          _SettingsTile(
            icon: Icons.info_outline,
            title: 'ReadLog',
            subtitle: '${L10n.get('version', p.locale)} $_version',
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              L10n.get('settings_about', p.locale),
              style: const TextStyle(
                color: Colors.white24,
                fontSize: 11,
                height: 1.5,
              ),
            ),
          ),
          _SettingsTile(
            icon: Icons.help_outline,
            title: L10n.get('settings_tutorial', p.locale),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TutorialScreen(isFromSettings: true),
              ),
            ),
            showArrow: true,
          ),
          _SettingsTile(
            icon: Icons.privacy_tip_outlined,
            title: L10n.get('settings_privacy', p.locale),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
            ),
            showArrow: true,
          ),
          // --- Language section ---
          _SettingsSectionHeader(L10n.get('language', p.locale)),
          _SettingsTile(
            icon: Icons.language,
            title: L10n.get(
              p.locale == 'ja' ? 'japanese' : 'english',
              p.locale,
            ),
            subtitle: L10n.get('language', p.locale),
            onTap: () => _showLanguageDialog(context, p),
            showArrow: true,
          ),
          // --- Data section ---
          _SettingsSectionHeader(L10n.get('settings_data_mgmt', p.locale)),
          _SettingsTile(
            icon: Icons.delete_outline,
            title: L10n.get('settings_delete_all', p.locale),
            subtitle: L10n.get('settings_delete_all_sub', p.locale),
            titleColor: Colors.redAccent,
            onTap: () => _confirmClearAll(context, p),
          ),
          _SettingsSectionHeader(
            L10n.get('settings_backup', p.locale),
            onHelpTap: () => _showHelp(
              context,
              p.locale == 'ja'
                  ? "【エクスポートの手順】\n1. 「データをエクスポート」をタップします。\n2. 保存先（Googleドライブやメールなど）を選びます。\n3. 「readlog_backup.json」というファイルが保存されます。\n\n【インポートの手順】\n1. 「データをインポート」をタップします。\n2. 保存しておいたバックアップファイルを選びます。\n3. 記録が現在の本棚に復元されます。"
                  : "[Export Steps]\n1. Tap 'Export Data'.\n2. Choose destination (Google Drive, Email, etc.).\n3. 'readlog_backup.json' will be saved.\n\n[Import Steps]\n1. Tap 'Import Data'.\n2. Select your backup file.\n3. Records will be restored to your current library.",
              p.locale,
            ),
          ),
          _SettingsTile(
            icon: Icons.cloud_upload_outlined,
            title: L10n.get('settings_export', p.locale),
            subtitle: L10n.get('settings_export_sub', p.locale),
            onTap: () async {
              final data = p.exportData();
              if (kIsWeb) {
                // Webではファイルを生成しづらいため、テキストとして共有または
                // 将来的にはダウンロード処理を実装
                await Share.share(data, subject: 'ReadLog Backup');
              } else {
                final appDir = await getTemporaryDirectory();
                final file = File("${appDir.path}/readlog_backup.json");
                await file.writeAsString(data);
                await Share.shareXFiles([
                  XFile(file.path),
                ], text: 'ReadLog Backup');
              }
            },
            showArrow: true,
          ),
          _SettingsTile(
            icon: Icons.copy_all_outlined,
            title: p.locale == 'ja' ? 'クリップボードにコピー' : 'Copy to Clipboard',
            subtitle: p.locale == 'ja'
                ? 'データを文字としてコピーします'
                : 'Copy data as text',
            onTap: () async {
              final data = p.exportData();
              await Clipboard.setData(ClipboardData(text: data));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    p.locale == 'ja' ? "コピーしました" : "Copied to clipboard",
                  ),
                ),
              );
            },
          ),
          _SettingsTile(
            icon: Icons.cloud_download_outlined,
            title: L10n.get('settings_import', p.locale),
            subtitle: L10n.get('settings_import_sub', p.locale),
            onTap: () async {
              final result = await FilePicker.platform.pickFiles(
                type: FileType.custom,
                allowedExtensions: ['json'],
                withData: kIsWeb, // Webではデータとして読み込む
              );
              if (result != null) {
                String? content;
                if (kIsWeb) {
                  final bytes = result.files.single.bytes;
                  if (bytes != null) {
                    content = utf8.decode(bytes);
                  }
                } else if (result.files.single.path != null) {
                  final file = File(result.files.single.path!);
                  content = await file.readAsString();
                }

                if (content != null) {
                  p.importData(content);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        p.locale == 'ja' ? "データを復元しました" : "Data restored",
                      ),
                    ),
                  );
                }
              }
            },
            showArrow: true,
          ),
          _SettingsTile(
            icon: Icons.paste_outlined,
            title: p.locale == 'ja' ? 'クリップボードから復元' : 'Import from Clipboard',
            subtitle: p.locale == 'ja'
                ? 'コピーした文字から復元します'
                : 'Restore from clipboard text',
            onTap: () async {
              final data = await Clipboard.getData(Clipboard.kTextPlain);
              if (data?.text != null) {
                p.importData(data!.text!);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      p.locale == 'ja' ? "データを復元しました" : "Data restored",
                    ),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }

  void _showLanguageDialog(BuildContext context, BookProvider p) {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L10n.get('language', p.locale)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text("日本語"),
              onTap: () {
                p.setLocale('ja');
                Navigator.pop(c);
              },
              trailing: p.locale == 'ja' ? const Icon(Icons.check) : null,
            ),
            ListTile(
              title: const Text("English"),
              onTap: () {
                p.setLocale('en');
                Navigator.pop(c);
              },
              trailing: p.locale == 'en' ? const Icon(Icons.check) : null,
            ),
          ],
        ),
      ),
    );
  }

  void _confirmClearAll(BuildContext context, BookProvider p) {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L10n.get('clear_all', p.locale)),
        content: Text(L10n.get('clear_all_confirm', p.locale)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(L10n.get('cancel', p.locale)),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            onPressed: () {
              p.prefs.clear();
              final isJa = p.locale == 'ja';
              p.books = [
                Book(
                  id: '1',
                  title: isJa ? '吾輩は猫である' : 'I Am a Cat',
                  author: isJa ? '夏目漱石' : 'Natsume Soseki',
                  coverColor: const Color(0xFF2D4030),
                ),
              ];
              p.masterGenres = isJa
                  ? ['小説', '学術書', 'エッセイ', '漫画']
                  : ["Fiction", "Academic", "Essay", "Manga"];
              p.masterEmotions = isJa
                  ? [
                      CustomTag(label: 'ワクワク', color: Colors.orange),
                      CustomTag(label: '感動', color: Colors.redAccent),
                      CustomTag(label: '切ない', color: Colors.blueGrey),
                    ]
                  : [
                      CustomTag(label: "Exciting", color: Colors.orange),
                      CustomTag(label: "Touching", color: Colors.redAccent),
                      CustomTag(label: "Sentimental", color: Colors.blueGrey),
                    ];
              p.update();
              Navigator.pop(c);
              Navigator.pop(context);
            },
            child: Text(L10n.get('delete', p.locale)),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onHelpTap;
  const _SettingsSectionHeader(this.title, {this.onHelpTap});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 0, 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 11,
            letterSpacing: 2,
          ),
        ),
        if (onHelpTap != null)
          IconButton(
            onPressed: onHelpTap,
            icon: const Icon(
              Icons.help_outline,
              color: Colors.white24,
              size: 18,
            ),
          ),
      ],
    ),
  );
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool showArrow;
  final Color? titleColor;
  const _SettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.showArrow = false,
    this.titleColor,
  });
  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: titleColor ?? Colors.white54),
    title: Text(
      title,
      style: TextStyle(color: titleColor ?? const Color(0xFFD4CFC9)),
    ),
    subtitle: subtitle != null
        ? Text(
            subtitle!,
            style: const TextStyle(color: Colors.white38, fontSize: 12),
          )
        : null,
    trailing: showArrow
        ? const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.white24)
        : null,
    onTap: onTap,
  );
}

// --- Tutorial Screen ---
class TutorialScreen extends StatefulWidget {
  final bool isFromSettings;
  const TutorialScreen({super.key, this.isFromSettings = false});
  @override
  State<TutorialScreen> createState() => _TutorialScreenState();
}

class _TutorialScreenState extends State<TutorialScreen> {
  final PageController _pc = PageController();
  int _page = 0;

  final List<Map<String, String>> _steps = [
    {
      't': 'ようこそ、ReadLogへ',
      'd': 'ReadLogは「計測」と「記録」を通じて、あなたの読書をサポートするアプリです。',
      'i': '📚',
    },
    {
      't': '本を追加する',
      'd': 'まずは右下の「＋」ボタンから、今読んでいる本を登録しましょう。タイトルと著者を入力するだけで準備完了です。',
      'i': '➕',
    },
    {
      't': '読書を計測する',
      'd': '本をタップして「計測スタート」を押すと、あなたの読書時間を記録できます。一時停止やメモの追加も可能です。',
      'i': '⏱️',
    },
    {
      't': '統計を見る',
      'd': '本ごとの詳細や、全体のレポートから読書の習慣を確認できます。ページ数や時間の推移をグラフで楽しみましょう。',
      'i': '📊',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context);
    return Scaffold(
      backgroundColor: const Color(0xFF1E1C1A),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pc,
                onPageChanged: (v) => setState(() => _page = v),
                itemCount: _steps.length,
                itemBuilder: (c, i) => Padding(
                  padding: const EdgeInsets.all(40),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _steps[i]['i']!,
                        style: const TextStyle(fontSize: 100),
                      ),
                      const SizedBox(height: 48),
                      Text(
                        _steps[i]['t']!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        _steps[i]['d']!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 16,
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(40),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: List.generate(
                      _steps.length,
                      (i) => Container(
                        margin: const EdgeInsets.only(right: 8),
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _page == i ? Colors.brown : Colors.white24,
                        ),
                      ),
                    ),
                  ),
                  _tutorialBtn(
                    l: _page == _steps.length - 1
                        ? L10n.get('tutorial_start', p.locale)
                        : L10n.get('tutorial_next', p.locale),
                    c: Colors.brown,
                    onTap: () {
                      if (_page == _steps.length - 1) {
                        if (!widget.isFromSettings) {
                          p.prefs.setBool('first_launch', false);
                          Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const BookShelfScreen(),
                            ),
                          );
                        } else {
                          Navigator.pop(context);
                        }
                      } else {
                        _pc.nextPage(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tutorialBtn({
    required String l,
    required Color c,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(
          l,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1C1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2723),
        iconTheme: const IconThemeData(color: Colors.white70),
        title: const Text(
          'PRIVACY POLICY',
          style: TextStyle(
            color: Color(0xFFD4CFC9),
            fontSize: 13,
            letterSpacing: 3,
          ),
        ),
      ),
      body: const SingleChildScrollView(
        padding: EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PolicySection(
              title: 'はじめに',
              body:
                  '''ReadLog（以下「本アプリ」）は、個人の読書記録・計測を目的としたアプリケーションです。本アプリのプライバシーポリシーについて説明します。''',
            ),
            _PolicySection(
              title: '収集・保存する情報',
              body: '''本アプリが保存するデータは以下の通りです。

・登録した本のタイトル・著者・出版社などの情報
・読書の進捗・ページ数の記録
・読書時間の計測データ
・メモ・感想などのテキストデータ
・表紙として設定した画像（アプリ指定領域内にコピーして保存）

これらのデータはすべてお使いのデバイスのローカルストレージにのみ保存されます。''',
            ),
            _PolicySection(
              title: '外部への情報送信',
              body:
                  '''本アプリは、外部のサーバーや第三者にデータを送信または共有することは一切ありません。すべての情報はお使いのスマートフォン内に完結します。''',
            ),
            _PolicySection(
              title: 'デバイスの機能へのアクセス',
              body: '''本アプリは以下の機能にアクセスする場合があります。

・写真ライブラリ：本の表紙画像の設定時のみ、ユーザーの許可を得た後にアクセスします。

アクセスは機能の利用に必要な場合のみ行われ、それ以外の目的に使用されることはありません。''',
            ),
            _PolicySection(
              title: 'データの削除',
              body:
                  '''記録データは設定画面内の「すべてのデータを削除」よりいつでも削除できます。また、アプリをアンインストールすることでもすべてのデータが消去されます。''',
            ),
            _PolicySection(
              title: 'プライバシーポリシーの変更',
              body: '''本プライバシーポリシーは予告なく変更される場合があります。大きな変更がある場合はアプリ内でお知らせします。''',
            ),
          ],
        ),
      ),
    );
  }
}

class _PolicySection extends StatelessWidget {
  final String title, body;
  const _PolicySection({required this.title, required this.body});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Color(0xFFD4CFC9),
            fontWeight: FontWeight.bold,
            fontSize: 14,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          body,
          style: const TextStyle(
            color: Colors.white60,
            height: 1.7,
            fontSize: 13,
          ),
        ),
      ],
    ),
  );
}

class _DashboardWidget extends StatelessWidget {
  final BookProvider p;
  const _DashboardWidget({required this.p});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (c) => const GlobalReportScreen()),
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF2A2723),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _sItem(
              "${p.globalTotalPages}",
              L10n.get('stats_pages', p.locale).split(' ').last,
            ),
            _sItem(
              "${p.globalFinishedCount}",
              L10n.get('filter_finished', p.locale),
            ),
            _sItem(
              "${p.currentStreak}",
              L10n.get('stats_streak', p.locale).split(' ').last,
            ),
            const Icon(
              Icons.arrow_forward_ios,
              color: Colors.white24,
              size: 14,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sItem(String v, String l) => Column(
    children: [
      Text(
        v,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      Text(l, style: const TextStyle(color: Colors.white38, fontSize: 9)),
    ],
  );
}

class _BookCover extends StatelessWidget {
  final Book book;
  final double sizeMultiplier;
  final bool isShelf;
  const _BookCover({
    required this.book,
    required this.sizeMultiplier,
    this.isShelf = false,
  });

  Widget? _buildFinishedBadge() {
    if (!book.isFinished) return null;
    return Positioned(
      top: 0,
      left: 0,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: const BoxDecoration(
          color: Colors.orangeAccent,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(4),
            bottomRight: Radius.circular(8),
          ),
          boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4)],
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check, size: 10, color: Colors.white),
            SizedBox(width: 4),
            Text(
              "FINISHED",
              style: TextStyle(
                color: Colors.white,
                fontSize: 8,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isShelf
          ? () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (c) => BookDetailScreen(bookId: book.id),
              ),
            )
          : null,
      onLongPress: isShelf
          ? () {
              showDialog(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(
                    L10n.get(
                      'delete',
                      Provider.of<BookProvider>(context, listen: false).locale,
                    ),
                  ),
                  content: Text(
                    Provider.of<BookProvider>(context, listen: false).locale ==
                            'ja'
                        ? "「${book.title}」を削除しますか？\nこの操作は取り消せません。"
                        : "Delete \"${book.title}\"?\nThis action cannot be undone.",
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text("キャンセル"),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                      ),
                      onPressed: () {
                        Provider.of<BookProvider>(
                          context,
                          listen: false,
                        ).removeBook(book.id);
                        HapticFeedback.mediumImpact();
                        Navigator.pop(c);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text("「${book.title}」を削除しました"),
                            backgroundColor: Colors.brown[800],
                          ),
                        );
                      },
                      child: Text(
                        L10n.get(
                          'delete',
                          Provider.of<BookProvider>(
                            context,
                            listen: false,
                          ).locale,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }
          : null,
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: book.coverColor,
              borderRadius: BorderRadius.circular(4),
              image: book.coverImagePath != null
                  ? DecorationImage(
                      image: kIsWeb
                          ? NetworkImage(book.coverImagePath!)
                          : (File(book.coverImagePath!).existsSync()
                                    ? FileImage(File(book.coverImagePath!))
                                    : null)
                                as ImageProvider<Object>,
                      fit: BoxFit.cover,
                    )
                  : null,
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 8,
                  offset: Offset(4, 4),
                ),
              ],
            ),
            child: book.showTitleOnCover
                ? Align(
                    alignment: book.isVerticalTitle
                        ? Alignment.centerRight
                        : Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.all(12 * sizeMultiplier),
                      child: Text(
                        book.isVerticalTitle
                            ? book.title.split('').join('\n')
                            : book.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14 * sizeMultiplier,
                          shadows: const [
                            Shadow(blurRadius: 8, color: Colors.black),
                          ],
                        ),
                      ),
                    ),
                  )
                : null,
          ),
          if (_buildFinishedBadge() != null) _buildFinishedBadge()!,
        ],
      ),
    );
  }
}

// --- Global Report Screen ---
class GlobalReportScreen extends StatefulWidget {
  const GlobalReportScreen({super.key});
  @override
  State<GlobalReportScreen> createState() => _GlobalReportScreenState();
}

class _GlobalReportScreenState extends State<GlobalReportScreen> {
  StatsPeriod _period = StatsPeriod.all;

  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context);
    List<DailyRecord> allHistory = p.books.expand((b) {
      return b.history.map(
        (h) => DailyRecord(h.date, h.pagesRead, h.duration, bookTitle: b.title),
      );
    }).toList();
    allHistory.sort((a, b) => a.date.compareTo(b.date));

    // フィルタリング
    final now = DateTime.now();
    if (_period == StatsPeriod.week) {
      allHistory = allHistory
          .where((h) => h.date.isAfter(now.subtract(const Duration(days: 7))))
          .toList();
    } else if (_period == StatsPeriod.month) {
      allHistory = allHistory
          .where((h) => h.date.isAfter(now.subtract(const Duration(days: 30))))
          .toList();
    }

    double periodAvg = 0;
    if (allHistory.isNotEmpty) {
      int totalPages = allHistory.fold(0, (sum, h) => sum + h.pagesRead);
      // 統計の分母：
      // 「記録がある最初の日の翌日から今日」までの日数。
      // ただし、選択期間（7日/30日）が上限。
      int daysSinceStart = now.difference(allHistory.first.date).inDays + 1;
      int periodLimit = _period == StatsPeriod.week
          ? 7
          : (_period == StatsPeriod.month ? 30 : 99999);

      int denominator = daysSinceStart > periodLimit
          ? periodLimit
          : daysSinceStart;
      periodAvg = totalPages / (denominator > 0 ? denominator : 1);
    }

    return Scaffold(
      backgroundColor: const Color(0xFF1E1C1A),
      appBar: AppBar(
        title: Text(
          p.locale == 'ja' ? "全体レポート" : "GLOBAL REPORT",
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            letterSpacing: 4,
          ),
        ),
        backgroundColor: Colors.transparent,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth > 800;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _sectionHeader(L10n.get('stats_period', p.locale)),
                    SegmentedButton<StatsPeriod>(
                      segments: const [
                        ButtonSegment(
                          value: StatsPeriod.week,
                          label: Text("1W", style: TextStyle(fontSize: 8)),
                        ),
                        ButtonSegment(
                          value: StatsPeriod.month,
                          label: Text("1M", style: TextStyle(fontSize: 8)),
                        ),
                        ButtonSegment(
                          value: StatsPeriod.all,
                          label: Text("ALL", style: TextStyle(fontSize: 8)),
                        ),
                      ],
                      selected: {_period},
                      onSelectionChanged: (Set<StatsPeriod> s) =>
                          setState(() => _period = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: isWide ? 4 : 2,
                  childAspectRatio: 1.6,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                  children: [
                    _statCard(
                      L10n.get('stats_pages', p.locale),
                      "${allHistory.fold(0, (int sum, h) => sum + h.pagesRead)}",
                    ),
                    _statCard(
                      L10n.get('stats_avg', p.locale),
                      "${periodAvg.toStringAsFixed(1)} p/d",
                    ),
                    _statCard(
                      L10n.get('stats_days', p.locale),
                      "${p.avgDaysToFinish.toStringAsFixed(1)} d",
                    ),
                    _statCard(
                      L10n.get('stats_streak', p.locale),
                      "${p.currentStreak} d",
                    ),
                  ],
                ),
                const SizedBox(height: 40),
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _sectionHeader(
                              L10n.get('stats_progress', p.locale),
                            ),
                            Container(
                              height: 250,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.05),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: GlobalProgressPainterWidget(
                                history: allHistory,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 32),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _sectionHeader(L10n.get('stats_genre', p.locale)),
                            _buildGenreChart(p),
                          ],
                        ),
                      ),
                    ],
                  )
                else ...[
                  _sectionHeader(L10n.get('stats_progress', p.locale)),
                  Container(
                    height: 220,
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: GlobalProgressPainterWidget(history: allHistory),
                  ),
                  const SizedBox(height: 40),
                  _sectionHeader(L10n.get('stats_genre', p.locale)),
                  _buildGenreChart(p),
                ],
                const SizedBox(height: 100),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _sectionHeader(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      t,
      style: const TextStyle(
        color: Colors.white38,
        fontSize: 10,
        letterSpacing: 2,
      ),
    ),
  );
  Widget _statCard(String l, String v) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFF2A2723),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(),
        Text(
          v,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(l, style: const TextStyle(color: Colors.white38, fontSize: 9)),
      ],
    ),
  );
  Widget _buildGenreChart(BookProvider p) {
    final stats = {};
    for (var b in p.books) {
      if (b.selectedGenre.isNotEmpty) {
        stats[b.selectedGenre] = (stats[b.selectedGenre] ?? 0) + 1;
      }
    }
    if (stats.isEmpty) {
      return Text(
        p.locale == 'ja' ? "データなし" : "No Data",
        style: const TextStyle(color: Colors.white24),
      );
    }
    return Column(
      children: stats.entries
          .map(
            (e) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: Text(
                      e.key,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10,
                      ),
                    ),
                  ),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: e.value / p.books.length,
                      backgroundColor: Colors.white10,
                      color: Colors.brown,
                      minHeight: 8,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    "${e.value}",
                    style: const TextStyle(color: Colors.white38, fontSize: 10),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}

class GlobalProgressPainterWidget extends StatefulWidget {
  final List<DailyRecord> history;
  const GlobalProgressPainterWidget({super.key, required this.history});
  @override
  State<GlobalProgressPainterWidget> createState() =>
      _GlobalProgressPainterWidgetState();
}

class _GlobalProgressPainterWidgetState
    extends State<GlobalProgressPainterWidget> {
  @override
  Widget build(BuildContext context) {
    if (widget.history.isEmpty) {
      return const Center(
        child: Text("No Data", style: TextStyle(color: Colors.white24)),
      );
    }

    int cumulative = 0;
    final List<FlSpot> spots = [];
    for (int i = 0; i < widget.history.length; i++) {
      cumulative += widget.history[i].pagesRead;
      spots.add(FlSpot(i.toDouble(), cumulative.toDouble()));
    }

    final maxVal = cumulative.toDouble();
    double yInterval = 100;
    if (maxVal > 500) yInterval = 200;
    if (maxVal > 1000) yInterval = 500;
    if (maxVal > 5000) yInterval = 1000;

    return LineChart(
      LineChartData(
        gridData: FlGridData(
          show: true,
          drawVerticalLine: true,
          horizontalInterval: yInterval,
          getDrawingHorizontalLine: (value) =>
              FlLine(color: Colors.white.withOpacity(0.05), strokeWidth: 1),
          getDrawingVerticalLine: (value) =>
              FlLine(color: Colors.white.withOpacity(0.05), strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          show: true,
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              interval: (widget.history.length / 4).clamp(1.0, 999.0),
              getTitlesWidget: (value, meta) {
                int idx = value.toInt();
                if (idx < 0 || idx >= widget.history.length) {
                  return const SizedBox();
                }
                final date = widget.history[idx].date;
                return Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: Text(
                    DateFormat('MM/dd').format(date),
                    style: const TextStyle(color: Colors.white38, fontSize: 8),
                  ),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: yInterval,
              reservedSize: 35,
              getTitlesWidget: (value, meta) {
                if (value == 0) return const SizedBox();
                return Text(
                  "${value.toInt()}",
                  style: const TextStyle(color: Colors.white24, fontSize: 8),
                );
              },
            ),
          ),
        ),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            color: Colors.brown,
            barWidth: 3,
            isStrokeCapRound: true,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              color: Colors.brown.withOpacity(0.1),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (spot) => const Color(0xFF2A2723),
            getTooltipItems: (touchedSpots) {
              return touchedSpots.map((spot) {
                final idx = spot.x.toInt();
                if (idx < 0 || idx >= widget.history.length) return null;
                final date = widget.history[idx].date;
                return LineTooltipItem(
                  "${DateFormat('yyyy/MM/dd').format(date)}\n${spot.y.toInt()} pages",
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                );
              }).toList();
            },
          ),
        ),
      ),
    );
  }
}

// --- Book Detail Screen ---
class BookDetailScreen extends StatefulWidget {
  final String bookId;
  const BookDetailScreen({super.key, required this.bookId});
  @override
  State<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends State<BookDetailScreen> {
  bool isNoteTab = true,
      isEditing = false,
      isCoverSettingsOpen = false,
      isBasicInfoOpen = true;
  late TextEditingController _synCtrl,
      _impCtrl,
      _pageCtrl,
      _titleCtrl,
      _authorCtrl,
      _pubCtrl,
      _dateCtrl,
      _transCtrl,
      _startCtrl,
      _endCtrl;
  late List<TextEditingController> _logCtrls;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    final b = _getB();
    _synCtrl = TextEditingController(text: b.synopsis);
    _impCtrl = TextEditingController(text: b.impression);
    _pageCtrl = TextEditingController(
      text: b.totalPages > 0 ? b.totalPages.toString() : "",
    );
    _titleCtrl = TextEditingController(text: b.title);
    _authorCtrl = TextEditingController(text: b.author);
    _pubCtrl = TextEditingController(text: b.publisher);
    _dateCtrl = TextEditingController(text: b.publishDate);
    _transCtrl = TextEditingController(text: b.translator);
    _startCtrl = TextEditingController(text: b.startDate);
    _endCtrl = TextEditingController(text: b.endDate);
    _logCtrls = b.sessionLogs
        .map((l) => TextEditingController(text: l.content))
        .toList();
  }

  Book _getB() => Provider.of<BookProvider>(
    context,
    listen: false,
  ).books.firstWhere((b) => b.id == widget.bookId);

  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context);
    final b = p.books.firstWhere((book) => book.id == widget.bookId);
    return Scaffold(
      backgroundColor: isNoteTab
          ? const Color(0xFFFFF9E5)
          : const Color(0xFF1E1C1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2723),
        foregroundColor: const Color(0xFFD4CFC9),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () => _showHelp(
              context,
              isNoteTab
                  ? L10n.get('details_help', p.locale)
                  : L10n.get('data_help', p.locale),
              p.locale,
            ),
          ),
          IconButton(
            icon: Icon(isEditing ? Icons.check : Icons.edit),
            onPressed: () {
              if (isEditing) {
                if (!_formKey.currentState!.validate()) return;
                b.title = _titleCtrl.text;
                b.author = _authorCtrl.text;
                b.publisher = _pubCtrl.text;
                b.publishDate = _dateCtrl.text;
                b.translator = _transCtrl.text;
                b.startDate = _startCtrl.text;
                b.endDate = _endCtrl.text;
                b.synopsis = _synCtrl.text;
                b.impression = _impCtrl.text;
                b.totalPages = int.tryParse(_pageCtrl.text) ?? 0;
                for (int i = 0; i < b.sessionLogs.length; i++) {
                  b.sessionLogs[i].content = _logCtrls[i].text;
                }
                p.update();
              }
              setState(() => isEditing = !isEditing);
            },
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth > 800;
          if (isWide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 左側：固定の表紙・基本情報エリア
                Container(
                  width: 320,
                  decoration: BoxDecoration(
                    color: b.coverColor.withOpacity(0.05),
                    border: Border(
                      right: BorderSide(color: Colors.white.withOpacity(0.1)),
                    ),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      children: [
                        SizedBox(
                          width: 180,
                          height: 270,
                          child: _BookCover(book: b, sizeMultiplier: 1.8),
                        ),
                        const SizedBox(height: 32),
                        Text(
                          b.title,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: isNoteTab ? Colors.brown : Colors.white,
                          ),
                        ),
                        Text(
                          b.author,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            color: isNoteTab
                                ? Colors.brown.withOpacity(0.7)
                                : Colors.white70,
                          ),
                        ),
                        const SizedBox(height: 40),
                        // 進捗サマリー
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.black12,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CircularProgressIndicator(
                                value: b.progress,
                                strokeWidth: 6,
                                backgroundColor: Colors.white10,
                                color: Colors.brown,
                              ),
                              const SizedBox(width: 16),
                              Text(
                                "${(b.progress * 100).toInt()}%",
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // 右側：タブとコンテンツ
                Expanded(
                  child: Column(
                    children: [
                      _buildTabs(),
                      Expanded(
                        child: isNoteTab
                            ? _buildNoteView(b, p, hideCover: true)
                            : _buildDataView(b, p, hideCover: true),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }
          // スマホ用レイアウト
          return GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  _buildTabs(),
                  Expanded(
                    child: isNoteTab
                        ? _buildNoteView(b, p)
                        : _buildDataView(b, p),
                  ),
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (c) => MeasuringScreen(book: b)),
        ),
        backgroundColor: const Color(0xFF5D2E2E),
        child: const Icon(Icons.timer, color: Colors.white),
      ),
    );
  }

  Widget _buildTabs() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _tBtn("NOTE", isNoteTab, () => setState(() => isNoteTab = true)),
        const SizedBox(width: 40),
        _tBtn("DATA", !isNoteTab, () => setState(() => isNoteTab = false)),
      ],
    ),
  );
  Widget _tBtn(String l, bool a, VoidCallback o) => GestureDetector(
    onTap: o,
    child: Text(
      l,
      style: TextStyle(
        color: a ? (isNoteTab ? Colors.brown : Colors.white) : Colors.grey,
        fontWeight: FontWeight.bold,
      ),
    ),
  );

  Widget _buildNoteView(Book b, BookProvider p, {bool hideCover = false}) =>
      ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!hideCover)
            Center(
              child: SizedBox(
                width: 160,
                height: 240,
                child: _BookCover(book: b, sizeMultiplier: 1.5),
              ),
            ),
          if (isEditing) ...[
            _buildBasicInfoEdit(b, p),
            _buildCoverSettings(b, p),
          ] else ...[
            _sectionTitle(L10n.get('basic_info', p.locale)),
            Text(
              "${b.title} / ${b.author}",
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.black87,
              ),
            ),
            if (b.publisher.isNotEmpty)
              Text(
                "${p.locale == 'ja' ? '出版社' : 'Publisher'}: ${b.publisher}",
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            _sectionTitle(L10n.get('genre', p.locale)),
            _buildGenreList(b, p),
          ],
          const SizedBox(height: 10),
          _sectionTitle("EMOTIONS"),
          _buildEmotionList(b, p),
          _buildField(
            L10n.get('synopsis', p.locale),
            _synCtrl,
            b.synopsis,
            p.locale,
          ),
          _buildField(
            L10n.get('thoughts', p.locale),
            _impCtrl,
            b.impression,
            p.locale,
          ),
          if (b.sessionLogs.isNotEmpty) ...[
            _sectionTitle(L10n.get('session_logs', p.locale)),
            ...List.generate(
              b.sessionLogs.length,
              (i) => _buildLogItem(b.sessionLogs[i], i, p),
            ),
          ],
          const SizedBox(height: 100),
        ],
      );

  Widget _buildBasicInfoEdit(Book b, BookProvider p) => Column(
    children: [
      ListTile(
        title: Text(L10n.get('edit_basic', p.locale)),
        trailing: Icon(
          isBasicInfoOpen ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
        ),
        onTap: () => setState(() => isBasicInfoOpen = !isBasicInfoOpen),
      ),
      if (isBasicInfoOpen)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              TextField(
                controller: _titleCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('edit_title', p.locale),
                ),
              ),
              TextField(
                controller: _authorCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('edit_author', p.locale),
                ),
              ),
              TextField(
                controller: _transCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('edit_trans', p.locale),
                ),
              ),
              TextField(
                controller: _pubCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('edit_pub', p.locale),
                ),
              ),
              TextField(
                controller: _dateCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('edit_date', p.locale),
                ),
              ),
              TextFormField(
                controller: _pageCtrl,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('edit_pages', p.locale),
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  final num = int.tryParse(v);
                  if (num == null || num < 0 || num > 99999) {
                    return p.locale == 'ja'
                        ? "0~99999の範囲で入力してね"
                        : "Out of range (0-99999)";
                  }
                  return null;
                },
              ),
              _buildDatePickerRow(
                L10n.get('edit_start', p.locale),
                _startCtrl,
                p.locale,
              ),
              if (b.isFinished)
                _buildDatePickerRow(
                  L10n.get('edit_end', p.locale),
                  _endCtrl,
                  p.locale,
                ),
              const SizedBox(height: 16),
              SwitchListTile(
                title: Text(
                  L10n.get('edit_finished', p.locale),
                  style: const TextStyle(fontSize: 14),
                ),
                value: b.isFinished,
                activeColor: Colors.brown,
                onChanged: (v) {
                  setState(() {
                    b.isFinished = v;
                    if (v && b.endDate.isEmpty) {
                      b.endDate = DateTime.now().toString().split(' ')[0];
                      _endCtrl.text = b.endDate;
                    }
                  });
                },
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  L10n.get('genre', p.locale),
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
              _buildGenreList(b, p),
            ],
          ),
        ),
    ],
  );

  Widget _buildDatePickerRow(
    String label,
    TextEditingController ctrl, [
    String? lang,
  ]) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: InkWell(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: DateTime.tryParse(ctrl.text) ?? DateTime.now(),
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
          builder: (context, child) {
            return Theme(
              data: ThemeData.dark().copyWith(
                colorScheme: const ColorScheme.dark(
                  primary: Colors.brown,
                  onPrimary: Colors.white,
                  surface: Color(0xFF2A2723),
                  onSurface: Colors.white,
                ),
                dialogBackgroundColor: const Color(0xFF1E1C1A),
              ),
              child: child!,
            );
          },
        );
        if (picked != null) {
          setState(() => ctrl.text = picked.toString().split(' ')[0]);
        }
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.calendar_today, size: 16),
        ),
        child: Text(
          ctrl.text.isEmpty
              ? (lang == 'ja' ? "日付を選択" : "Select date")
              : ctrl.text,
          style: const TextStyle(color: Colors.black87),
        ),
      ),
    ),
  );

  Widget _buildCoverSettings(Book b, BookProvider p) => Column(
    children: [
      ListTile(
        title: Text(L10n.get('cover_settings', p.locale)),
        trailing: Icon(
          isCoverSettingsOpen
              ? Icons.keyboard_arrow_up
              : Icons.keyboard_arrow_down,
        ),
        onTap: () => setState(() => isCoverSettingsOpen = !isCoverSettingsOpen),
      ),
      if (isCoverSettingsOpen)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              SwitchListTile(
                title: Text(L10n.get('show_title', p.locale)),
                activeColor: Colors.brown,
                value: b.showTitleOnCover,
                onChanged: (v) => setState(() => b.showTitleOnCover = v),
              ),
              SwitchListTile(
                title: Text(L10n.get('vertical_title', p.locale)),
                activeColor: Colors.brown,
                value: b.isVerticalTitle,
                onChanged: (v) => setState(() => b.isVerticalTitle = v),
              ),
              ListTile(
                leading: const Icon(Icons.image),
                title: Text(L10n.get('select_photo', p.locale)),
                onTap: () async {
                  final img = await ImagePicker().pickImage(
                    source: ImageSource.gallery,
                  );
                  if (img != null) {
                    if (kIsWeb) {
                      setState(() => b.coverImagePath = img.path);
                      p.update();
                    } else {
                      final appDir = await getApplicationDocumentsDirectory();
                      final fileName = path.basename(img.path);
                      final savedImage = await File(
                        img.path,
                      ).copy('${appDir.path}/$fileName');
                      setState(() => b.coverImagePath = savedImage.path);
                      p.update();
                    }
                  }
                },
              ),
              if (b.coverImagePath == null) ...[
                Text(
                  L10n.get('select_color', p.locale),
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children:
                      [
                            const Color(0xFF4E342E),
                            const Color(0xFF7B3219),
                            const Color(0xFF882D2D),
                            const Color(0xFF2D4030),
                            const Color(0xFF284852),
                            const Color(0xFF283552),
                            const Color(0xFF3B2852),
                            const Color(0xFF212121),
                          ]
                          .map(
                            (clr) => GestureDetector(
                              onTap: () => setState(() => b.coverColor = clr),
                              child: CircleAvatar(
                                backgroundColor: clr,
                                radius: 15,
                                child: b.coverColor == clr
                                    ? const Icon(
                                        Icons.check,
                                        size: 12,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                            ),
                          )
                          .toList(),
                ),
              ],
            ],
          ),
        ),
    ],
  );

  Widget _buildField(
    String t,
    TextEditingController ctrl,
    String v, [
    String? lang,
  ]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: Text(
              t,
              style: const TextStyle(
                fontSize: 10,
                color: Colors.black26,
                letterSpacing: 2,
              ),
            ),
          ),
          if (isEditing)
            IconButton(
              onPressed: () => _insertQuote(ctrl),
              icon: const Icon(
                Icons.format_quote,
                size: 18,
                color: Colors.brown,
              ),
            ),
        ],
      ),
      isEditing
          ? TextField(
              controller: ctrl,
              maxLines: null,
              style: const TextStyle(color: Colors.black87),
            )
          : Text(v, style: const TextStyle(height: 1.6, color: Colors.black87)),
    ],
  );

  Widget _buildLogItem(ReadingLog log, int i, BookProvider p) => Container(
    margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      border: Border.all(color: Colors.black12),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isEditing)
          _buildEditingField(_logCtrls[i])
        else
          Text(log.content, style: const TextStyle(color: Colors.black87)),
        if (log.tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 4,
              children: log.tags.map((t) => _miniTag(t, p)).toList(),
            ),
          ),
      ],
    ),
  );

  Widget _buildEditingField(TextEditingController ctrl) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: IconButton(
          onPressed: () => _insertQuote(ctrl),
          icon: const Icon(Icons.format_quote, size: 18, color: Colors.brown),
        ),
      ),
      TextField(
        controller: ctrl,
        maxLines: null,
        style: const TextStyle(color: Colors.black87),
      ),
    ],
  );

  void _insertQuote(TextEditingController ctrl) {
    final t = ctrl.text;
    final p = ctrl.selection.baseOffset < 0
        ? t.length
        : ctrl.selection.baseOffset;
    ctrl.value = TextEditingValue(
      text: t.replaceRange(p, p, "「」(p.)"),
      selection: TextSelection.collapsed(offset: p + 1),
    );
  }

  Widget _buildGenreList(Book b, BookProvider p) => Wrap(
    spacing: 8,
    children: isEditing
        ? [
            ...p.masterGenres.map(
              (g) => GestureDetector(
                onLongPress: () => _editTagDialog(
                  context,
                  g,
                  (nv) {
                    p.masterGenres[p.masterGenres.indexOf(g)] = nv;
                    p.update();
                  },
                  () {
                    p.masterGenres.remove(g);
                    p.update();
                  },
                ),
                child: ChoiceChip(
                  label: Text(g),
                  selected: b.selectedGenre == g,
                  onSelected: (v) =>
                      setState(() => b.selectedGenre = v ? g : ""),
                ),
              ),
            ),
            ActionChip(
              label: const Icon(Icons.add, size: 16),
              onPressed: () => _addTagDialog(context, (v) {
                p.masterGenres.add(v);
                p.update();
              }),
            ),
          ]
        : [if (b.selectedGenre.isNotEmpty) Chip(label: Text(b.selectedGenre))],
  );

  Widget _buildEmotionList(Book b, BookProvider p) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: isEditing
        ? [
            ...p.masterEmotions.map(
              (e) => GestureDetector(
                onLongPress: () => _editTagDialog(
                  context,
                  e.label,
                  (nv) {
                    e.label = nv;
                    p.update();
                  },
                  () {
                    p.masterEmotions.remove(e);
                    p.update();
                  },
                  hasColor: true,
                  initialColor: e.color,
                  onColorChange: (c) {
                    e.color = c;
                    p.update();
                  },
                ),
                child: FilterChip(
                  label: Text(e.label),
                  selectedColor: e.color,
                  selected: b.selectedEmotions.contains(e.label),
                  onSelected: (v) => setState(
                    () => v
                        ? b.selectedEmotions.add(e.label)
                        : b.selectedEmotions.remove(e.label),
                  ),
                ),
              ),
            ),
            ActionChip(
              label: const Icon(Icons.add, size: 16),
              onPressed: () => _addTagDialog(context, (v) {
                p.masterEmotions.add(CustomTag(label: v));
                p.update();
              }),
            ),
          ]
        : b.selectedEmotions
              .map(
                (e) => Chip(
                  label: Text(e, style: const TextStyle(color: Colors.white)),
                  backgroundColor: p.masterEmotions
                      .firstWhere(
                        (me) => me.label == e,
                        orElse: () => CustomTag(label: ""),
                      )
                      .color,
                ),
              )
              .toList(),
  );

  void _addTagDialog(BuildContext context, Function(String) onAdd) {
    final c = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("追加"),
        content: TextField(controller: c),
        actions: [
          TextButton(
            onPressed: () {
              if (c.text.isNotEmpty) onAdd(c.text);
              Navigator.pop(ctx);
            },
            child: const Text("追加"),
          ),
        ],
      ),
    );
  }

  void _editTagDialog(
    BuildContext context,
    String old,
    Function(String) onEdit,
    VoidCallback onDelete, {
    bool hasColor = false,
    Color? initialColor,
    Function(Color)? onColorChange,
  }) {
    final c = TextEditingController(text: old);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("編集"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: c),
            if (hasColor) ...[
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                children:
                    [
                          Colors.redAccent,
                          Colors.pinkAccent,
                          Colors.purpleAccent,
                          Colors.indigo,
                          Colors.blueAccent,
                          Colors.cyan,
                          Colors.teal,
                          Colors.green,
                          Colors.amber,
                          Colors.orange,
                          Colors.brown,
                          Colors.blueGrey,
                          Colors.white54,
                        ]
                        .map(
                          (clr) => GestureDetector(
                            onTap: () {
                              onColorChange!(clr);
                              Navigator.pop(ctx);
                            },
                            child: CircleAvatar(
                              backgroundColor: clr,
                              radius: 15,
                              child: initialColor == clr
                                  ? const Icon(
                                      Icons.check,
                                      size: 12,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          ),
                        )
                        .toList(),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              onDelete();
              Navigator.pop(ctx);
            },
            child: const Text("削除", style: TextStyle(color: Colors.red)),
          ),
          TextButton(
            onPressed: () {
              if (c.text.isNotEmpty) onEdit(c.text);
              Navigator.pop(ctx);
            },
            child: const Text("保存"),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      t,
      style: const TextStyle(
        fontSize: 10,
        color: Colors.black45,
        letterSpacing: 2,
        fontWeight: FontWeight.bold,
      ),
    ),
  );

  Widget _buildDataView(Book b, BookProvider p, {bool hideCover = false}) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!hideCover)
            Center(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 140,
                    height: 140,
                    child: CircularProgressIndicator(
                      value: b.progress,
                      strokeWidth: 10,
                      backgroundColor: Colors.white10,
                      color: Colors.brown,
                    ),
                  ),
                  Text(
                    "${(b.progress * 100).toInt()}%",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 30),
          Center(
            child: ElevatedButton.icon(
              onPressed: () => _showManualAddDialog(b, p),
              icon: const Icon(Icons.add, color: Colors.white),
              label: Text(L10n.get('manual_add_title', p.locale)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2A2723),
                foregroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 30),
          _sectionTitle("STATISTICS"),
          _statRow("Started", b.startDate.isEmpty ? "-" : b.startDate),
          if (b.isFinished)
            _statRow("Finished", b.endDate.isEmpty ? "-" : b.endDate),
          _statRow("Speed", "${b.avgSpeed.toStringAsFixed(2)} p/min"),
          if (!b.isFinished)
            _statRow("Finish Goal", "in ${b.estDaysToFinish} days"),
          const SizedBox(height: 40),
          _sectionHeader("PROGRESS CHART"),
          Container(
            height: 200,
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(16),
            ),
            child: ProgressPainterWidget(book: b),
          ),
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _sectionHeader(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      t,
      style: const TextStyle(
        color: Colors.white38,
        fontSize: 10,
        letterSpacing: 2,
      ),
    ),
  );
  Widget _statRow(String l, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(l, style: const TextStyle(color: Colors.white38)),
        Text(
          v,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    ),
  );

  void _showManualAddDialog(Book b, BookProvider p) {
    final pageCtrl = TextEditingController(text: b.lastReadPage.toString());
    final timeCtrl = TextEditingController(text: "30");
    final fKey = GlobalKey<FormState>();
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L10n.get('manual_add_title', p.locale)),
        content: Form(
          key: fKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: pageCtrl,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: L10n.get('current_page', p.locale),
                ),
                validator: (v) {
                  final num = int.tryParse(v ?? "");
                  return (num == null || num < 0 || num > 99999)
                      ? (p.locale == 'ja'
                            ? "0~99999の範囲で入力してね"
                            : "Out of range (0-99999)")
                      : null;
                },
              ),
              TextFormField(
                controller: timeCtrl,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) {
                  if (fKey.currentState!.validate()) {
                    final pNum = int.parse(pageCtrl.text);
                    final tNum = int.parse(timeCtrl.text);
                    final readP = pNum - b.lastReadPage;
                    b.history.add(
                      DailyRecord(
                        DateTime.now(),
                        readP > 0 ? readP : 0,
                        Duration(minutes: tNum),
                        bookTitle: b.title,
                      ),
                    );
                    b.lastReadPage = pNum;
                    p.update();
                    Navigator.pop(c);
                  }
                },
                decoration: InputDecoration(
                  labelText: p.locale == 'ja'
                      ? "読んだ時間 (分)"
                      : "Reading Time (min)",
                ),
                validator: (v) {
                  final num = int.tryParse(v ?? "");
                  return (num == null || num < 0 || num > 99999)
                      ? (p.locale == 'ja'
                            ? "0~99999の範囲で入力してね"
                            : "Out of range (0-99999)")
                      : null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(L10n.get('cancel', p.locale)),
          ),
          TextButton(
            onPressed: () {
              if (fKey.currentState!.validate()) {
                final pNum = int.parse(pageCtrl.text);
                final tNum = int.parse(timeCtrl.text);
                final readP = pNum - b.lastReadPage;
                b.history.add(
                  DailyRecord(
                    DateTime.now(),
                    readP > 0 ? readP : 0,
                    Duration(minutes: tNum),
                    bookTitle: b.title,
                  ),
                );
                b.lastReadPage = pNum;
                p.update();
                Navigator.pop(c);
              }
            },
            child: Text(L10n.get('add', p.locale)),
          ),
        ],
      ),
    );
  }

  Widget _miniTag(String label, BookProvider p) {
    final color = p.masterEmotions
        .firstWhere((e) => e.label == label, orElse: () => CustomTag(label: ""))
        .color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 10),
      ),
    );
  }
}

class ProgressPainterWidget extends StatefulWidget {
  final Book book;
  const ProgressPainterWidget({super.key, required this.book});
  @override
  State<ProgressPainterWidget> createState() => _ProgressPainterWidgetState();
}

class _ProgressPainterWidgetState extends State<ProgressPainterWidget> {
  @override
  Widget build(BuildContext context) {
    final history = widget.book.history;
    if (history.isEmpty) {
      return const Center(
        child: Text("No Data", style: TextStyle(color: Colors.white24)),
      );
    }

    int cumulative = 0;
    final List<FlSpot> spots = [];
    for (int i = 0; i < history.length; i++) {
      cumulative += history[i].pagesRead;
      spots.add(FlSpot(i.toDouble(), cumulative.toDouble()));
    }

    final maxVal =
        (widget.book.totalPages > cumulative
                ? widget.book.totalPages
                : (cumulative > 0 ? cumulative : 100))
            .toDouble();
    double yInterval = (maxVal / 5).clamp(10.0, 9999.0);

    return LineChart(
      LineChartData(
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: yInterval,
          getDrawingHorizontalLine: (value) =>
              FlLine(color: Colors.white.withOpacity(0.05), strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          show: true,
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              interval: (history.length / 4).clamp(1.0, 999.0),
              getTitlesWidget: (value, meta) {
                int idx = value.toInt();
                if (idx < 0 || idx >= history.length) return const SizedBox();
                final date = history[idx].date;
                return Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: Text(
                    DateFormat('MM/dd').format(date),
                    style: const TextStyle(color: Colors.white38, fontSize: 8),
                  ),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: yInterval,
              reservedSize: 35,
              getTitlesWidget: (value, meta) {
                if (value == 0) return const SizedBox();
                return Text(
                  "${value.toInt()}",
                  style: const TextStyle(color: Colors.white24, fontSize: 8),
                );
              },
            ),
          ),
        ),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: false,
            color: Colors.brown,
            barWidth: 3,
            isStrokeCapRound: true,
            dotData: FlDotData(
              show: true,
              getDotPainter: (spot, percent, barData, index) {
                bool hasMemo = widget.book.sessionLogs.any(
                  (l) =>
                      l.pageAt != null &&
                      (l.pageAt! - spot.y.toInt()).abs() < 5,
                );
                return FlDotCirclePainter(
                  radius: 3,
                  color: hasMemo ? Colors.orangeAccent : Colors.brown,
                  strokeWidth: 0,
                );
              },
            ),
            belowBarData: BarAreaData(
              show: true,
              color: Colors.brown.withOpacity(0.1),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (spot) => const Color(0xFF2A2723),
            getTooltipItems: (touchedSpots) {
              return touchedSpots.map((spot) {
                final idx = spot.x.toInt();
                if (idx < 0 || idx >= history.length) return null;
                final record = history[idx];
                final dateStr = DateFormat('yyyy/MM/dd').format(record.date);
                return LineTooltipItem(
                  "$dateStr\n+${record.pagesRead} pages (${record.duration.inMinutes} min)\nTotal: ${spot.y.toInt()} pages",
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                );
              }).toList();
            },
          ),
        ),
      ),
    );
  }
}

// --- Measuring Screen ---
class MeasuringScreen extends StatefulWidget {
  final Book book;
  const MeasuringScreen({super.key, required this.book});
  @override
  State<MeasuringScreen> createState() => _MeasuringScreenState();
}

class _MeasuringScreenState extends State<MeasuringScreen> {
  bool isPaused = false, noPageInput = false;
  Duration sessionTime = Duration.zero;
  late Timer _timer;
  final Map<int, TextEditingController> _controllers = {};

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!isPaused) setState(() => sessionTime += const Duration(seconds: 1));
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _finish() {
    final ctrl = TextEditingController();
    final fKey = GlobalKey<FormState>();
    showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final p = Provider.of<BookProvider>(context);
          return AlertDialog(
            title: Text(L10n.get('finish', p.locale)),
            content: Form(
              key: fKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CheckboxListTile(
                    title: Text(
                      L10n.get('no_page_input', p.locale),
                      style: const TextStyle(fontSize: 12),
                    ),
                    value: noPageInput,
                    onChanged: (v) => setDialogState(() => noPageInput = v!),
                  ),
                  if (!noPageInput)
                    TextFormField(
                      controller: ctrl,
                      keyboardType: TextInputType.number,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        hintText: L10n.get('current_page', p.locale),
                      ),
                      validator: (v) {
                        final num = int.tryParse(v ?? "");
                        return (num == null || num < 0 || num > 99999)
                            ? (p.locale == 'ja'
                                  ? "0~99999の範囲で入力してね"
                                  : "Out of range (0-99999)")
                            : null;
                      },
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(L10n.get('discard', p.locale)),
              ),
              TextButton(
                onPressed: () {
                  if (noPageInput || fKey.currentState!.validate()) {
                    final pVal = noPageInput
                        ? widget.book.lastReadPage
                        : int.parse(ctrl.text);
                    widget.book.history.add(
                      DailyRecord(
                        DateTime.now(),
                        pVal - widget.book.lastReadPage,
                        sessionTime,
                        bookTitle: widget.book.title,
                      ),
                    );
                    widget.book.lastReadPage = pVal;
                    for (var log in widget.book.sessionLogs) {
                      log.pageAt ??= pVal;
                    }
                    p.update();
                    Navigator.pop(c);
                    Navigator.pop(context);
                  }
                },
                child: Text(L10n.get('save', p.locale)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Provider.of<BookProvider>(context);
    return Scaffold(
      backgroundColor: const Color(0xFF1E1C1A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () => _showHelp(
              context,
              "読書計測画面です。\n\n・中央：読書時間\n・停止：計測を一時停止、または終了(STOP)できます\n・メモ追加：現在の経過時間に合わせてメモを残せます",
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: _BookCover(book: widget.book, sizeMultiplier: 1.0),
          ),
          const SizedBox(height: 40),
          Text(
            sessionTime.toString().split('.').first,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 60,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 40),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(24),
              itemCount: widget.book.sessionLogs.length,
              itemBuilder: (context, i) {
                final log = widget.book.sessionLogs[i];
                final ctrl = _controllers.putIfAbsent(
                  i,
                  () => TextEditingController(text: log.content),
                );
                return Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            onPressed: () {
                              final t = ctrl.text;
                              final pIdx = ctrl.selection.baseOffset < 0
                                  ? t.length
                                  : ctrl.selection.baseOffset;
                              ctrl.value = TextEditingValue(
                                text: t.replaceRange(pIdx, pIdx, "「」(p.)"),
                                selection: TextSelection.collapsed(
                                  offset: pIdx + 1,
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.format_quote,
                              color: Colors.brown,
                              size: 20,
                            ),
                          ),
                          IconButton(
                            onPressed: () =>
                                _showEmotionPicker(context, log, p),
                            icon: const Icon(
                              Icons.add_reaction_outlined,
                              color: Colors.white54,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                      TextField(
                        controller: ctrl,
                        onChanged: (v) => log.content = v,
                        style: const TextStyle(color: Colors.white),
                        maxLines: null,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText:
                              L10n.get('note_tab', p.locale).toLowerCase() +
                              "...",
                          hintStyle: const TextStyle(color: Colors.white24),
                        ),
                      ),
                      if (log.tags.isNotEmpty)
                        Wrap(
                          spacing: 4,
                          children: log.tags
                              .map((t) => _miniTag(t, p))
                              .toList(),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isPaused) ...[
                _btn(
                  onTap: () => setState(() => isPaused = false),
                  l: L10n.get('resume', p.locale),
                  c: Colors.blueGrey,
                ),
                const SizedBox(width: 20),
                _btn(
                  onTap: _finish,
                  l: L10n.get('finish', p.locale),
                  c: Colors.redAccent,
                ),
              ] else ...[
                _btn(
                  onTap: () => setState(() => isPaused = true),
                  l: L10n.get('pause', p.locale),
                  c: Colors.white24,
                ),
                const SizedBox(width: 20),
                _btn(
                  onTap: () {
                    setState(() {
                      widget.book.sessionLogs.insert(
                        0,
                        ReadingLog(content: "", createdAt: DateTime.now()),
                      );
                      _controllers.clear();
                    });
                  },
                  l: L10n.get('memo_add', p.locale),
                  c: Colors.brown,
                  w: true,
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  void _showEmotionPicker(
    BuildContext context,
    ReadingLog log,
    BookProvider p,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF2A2723),
      builder: (c) => Padding(
        padding: const EdgeInsets.all(24),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: p.masterEmotions
              .map(
                (e) => ActionChip(
                  backgroundColor: e.color,
                  label: Text(
                    e.label,
                    style: const TextStyle(color: Colors.white),
                  ),
                  onPressed: () {
                    setState(() {
                      if (!log.tags.contains(e.label)) log.tags.add(e.label);
                    });
                    Navigator.pop(c);
                  },
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  // --- Helpers ---
  Widget _miniTag(String label, BookProvider p) {
    final color = p.masterEmotions
        .firstWhere((e) => e.label == label, orElse: () => CustomTag(label: ""))
        .color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 10),
      ),
    );
  }

  Widget _btn({
    required VoidCallback onTap,
    required String l,
    required Color c,
    bool w = false,
  }) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: w ? 140 : 100,
      height: 60,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Center(
        child: Text(
          l,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    ),
  );
}

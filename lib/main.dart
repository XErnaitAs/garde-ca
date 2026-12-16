import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

const _ink = Color(0xFF172522);
const _muted = Color(0xFF718079);
const _green = Color(0xFF315F4B);
const _mint = Color(0xFFDCEBE2);
const _paper = Color(0xFFF4F6F2);
const _line = Color(0xFFE5EAE5);
const _uuid = Uuid();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const GardeCaApp());
}

class GardeCaApp extends StatelessWidget {
  const GardeCaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Garde ça',
      debugShowCheckedModeBanner: false,
      supportedLocales: const [Locale('fr'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: _paper,
        colorScheme: ColorScheme.fromSeed(seedColor: _green, brightness: Brightness.light),
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, surfaceTintColor: Colors.transparent, foregroundColor: _ink),
        inputDecorationTheme: InputDecorationTheme(
          filled: true, fillColor: Colors.white.withValues(alpha: .78),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: _line)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: _green, width: 1.4)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class LocalStore {
  LocalStore._();
  static final LocalStore instance = LocalStore._();
  Database? _db;

  Future<Directory> get _root async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'garde_ca'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> get _files async {
    final dir = Directory(p.join((await _root).path, 'documents'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = p.join((await _root).path, 'garde_ca.sqlite');
    _db = await openDatabase(dbPath, version: 1, onCreate: (db, version) async {
      await db.execute('''CREATE TABLE documents (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, category TEXT NOT NULL,
        store TEXT NOT NULL DEFAULT '', amount REAL, purchaseDate TEXT,
        warrantyMonths INTEGER NOT NULL DEFAULT 0, filePath TEXT NOT NULL,
        ocrText TEXT NOT NULL DEFAULT '', createdAt TEXT NOT NULL
      )''');
    });
    return _db!;
  }

  Future<List<Map<String, Object?>>> all({String query = '', String? category}) async {
    final db = await database;
    final clauses = <String>[];
    final args = <Object>[];
    if (query.trim().isNotEmpty) {
      clauses.add('(title LIKE ? OR store LIKE ? OR ocrText LIKE ?)');
      final q = '%${query.trim()}%';
      args.addAll([q, q, q]);
    }
    if (category != null && category != 'Tous') { clauses.add('category = ?'); args.add(category); }
    return db.query('documents', where: clauses.isEmpty ? null : clauses.join(' AND '), whereArgs: args, orderBy: 'createdAt DESC');
  }

  Future<int> count() async => Sqflite.firstIntValue(await (await database).rawQuery('SELECT COUNT(*) FROM documents')) ?? 0;

  Future<String> saveFile(String sourcePath, {String? extension}) async {
    final ext = extension ?? p.extension(sourcePath);
    final target = File(p.join((await _files).path, '${_uuid.v4()}$ext'));
    await File(sourcePath).copy(target.path);
    return target.path;
  }

  Future<void> insert(Map<String, Object?> data) async { await (await database).insert('documents', data, conflictAlgorithm: ConflictAlgorithm.replace); }
  Future<void> delete(String id, String filePath) async {
    await (await database).delete('documents', where: 'id = ?', whereArgs: [id]);
    final file = File(filePath);
    if (await file.exists()) await file.delete();
  }

  Future<void> update(Map<String, Object?> data) async { await (await database).update('documents', data, where: 'id = ?', whereArgs: [data['id']]); }

  Future<String> exportBackup() async {
    final rows = await all();
    final bundled = <Map<String, Object?>>[];
    for (final row in rows) {
      final item = Map<String, Object?>.from(row);
      final path = row['filePath'] as String;
      final file = File(path);
      item['fileBase64'] = await file.exists() ? base64Encode(await file.readAsBytes()) : null;
      item['fileExtension'] = p.extension(path).replaceFirst('.', '');
      item.remove('filePath');
      bundled.add(item);
    }
    return jsonEncode({'format': 'garde_ca_backup', 'version': 1, 'createdAt': DateTime.now().toIso8601String(), 'documents': bundled});
  }

  Future<int> importBackup(String json) async {
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    if (decoded['format'] != 'garde_ca_backup' || decoded['version'] != 1 || decoded['documents'] is! List) {
      throw const FormatException('Ce fichier ne semble pas être une sauvegarde Garde ça valide.');
    }
    var imported = 0;
    for (final raw in decoded['documents'] as List) {
      final item = Map<String, dynamic>.from(raw as Map);
      final encoded = item.remove('fileBase64') as String?;
      final oldId = item['id']?.toString() ?? _uuid.v4();
      final id = oldId;
      String newPath = '';
      if (encoded != null) {
        final ext = '.${(item['fileExtension'] ?? 'jpg').toString().replaceAll('.', '')}';
        final file = File(p.join((await _files).path, '${_uuid.v4()}$ext'));
        await file.writeAsBytes(base64Decode(encoded), flush: true);
        newPath = file.path;
      }
      item.remove('fileExtension');
      item['id'] = id;
      item['filePath'] = newPath;
      await insert(Map<String, Object?>.from(item));
      imported++;
    }
    return imported;
  }
}

const categories = ['Ticket', 'Facture', 'Garantie', 'Notice', 'Autre'];

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  int _refresh = 0;
  String _query = '';
  String _category = 'Tous';

  void _reload() => setState(() => _refresh++);

  @override
  void dispose() { super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: SafeArea(child: IndexedStack(index: _tab, children: [
        _home(), _documents(), _searchPage(), _settings(),
      ])),
      floatingActionButton: _tab == 0 || _tab == 1 || _tab == 2 ? FloatingActionButton.extended(
        onPressed: _addDocument, backgroundColor: _green, foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded), label: const Text('Ajouter'),
      ) : null,
      bottomNavigationBar: _navigation(),
    );
  }

  Widget _navigation() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: ClipRRect(borderRadius: BorderRadius.circular(28), child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
      child: Container(decoration: BoxDecoration(color: Colors.white.withValues(alpha: .82), border: Border.all(color: Colors.white, width: 1.2), borderRadius: BorderRadius.circular(28)),
        child: NavigationBar(height: 68, backgroundColor: Colors.transparent, indicatorColor: _mint, selectedIndex: _tab,
          onDestinationSelected: (v) => setState(() => _tab = v), destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Accueil'),
            NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder_rounded), label: 'Documents'),
            NavigationDestination(icon: Icon(Icons.search_rounded), label: 'Recherche'),
            NavigationDestination(icon: Icon(Icons.tune_rounded), label: 'Réglages'),
          ]),
      ),
    )),
  );

  Widget _header({String subtitle = 'Ton espace personnel'}) => Row(children: [
    Container(width: 46, height: 46, decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: _green.withValues(alpha: .18), blurRadius: 16, offset: const Offset(0, 6))]), child: const Icon(Icons.shield_moon_rounded, color: Colors.white, size: 25)),
    const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Garde ça', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _ink, letterSpacing: -.7)), Text(subtitle, style: const TextStyle(color: _muted, fontSize: 12))])),
    IconButton(onPressed: () => setState(() => _tab = 3), icon: const Icon(Icons.settings_outlined, color: _ink)),
  ]);

  Widget _home() => FutureBuilder<List<Map<String, Object?>>>(
    key: ValueKey(_refresh), future: LocalStore.instance.all(), builder: (context, snap) {
      final docs = snap.data ?? [];
      final expiring = docs.where((d) { final date = DateTime.tryParse((d['purchaseDate'] ?? '').toString()); final months = (d['warrantyMonths'] as int?) ?? 0; if (date == null || months <= 0) return false; final end = DateTime(date.year, date.month + months, date.day); return end.isAfter(DateTime.now()) && end.difference(DateTime.now()).inDays <= 60; }).toList();
      return ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 120), children: [
        _header(), const SizedBox(height: 26),
        const Text('Tout est bien gardé.', style: TextStyle(fontSize: 27, height: 1.12, fontWeight: FontWeight.w800, color: _ink, letterSpacing: -1)),
        const SizedBox(height: 7), const Text('Tes justificatifs, toujours à portée de main.', style: TextStyle(color: _muted, fontSize: 14)),
        const SizedBox(height: 22),
        _glassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('MON COFFRE-FORT', style: TextStyle(color: _muted, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.2)), Icon(Icons.verified_user_outlined, color: _green.withValues(alpha: .8))]),
          const SizedBox(height: 10), Text('${docs.length}', style: const TextStyle(color: _ink, fontSize: 38, fontWeight: FontWeight.w800, letterSpacing: -1.5)),
          const Text('documents enregistrés sur cet appareil', style: TextStyle(color: _muted, fontSize: 12)),
          const SizedBox(height: 18), Wrap(spacing: 8, runSpacing: 8, children: categories.map((c) => _countChip(c, docs.where((d) => d['category'] == c).length)).toList()),
        ])),
        const SizedBox(height: 25), _sectionTitle('Ajouter rapidement', 'Tout reste sur ton téléphone'),
        const SizedBox(height: 12), GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 1.55, children: [
          _quickAction(Icons.document_scanner_outlined, 'Scanner un ticket', () => _addDocument(initial: 'Ticket')),
          _quickAction(Icons.receipt_long_outlined, 'Ajouter une facture', () => _addDocument(initial: 'Facture')),
          _quickAction(Icons.verified_outlined, 'Enregistrer une garantie', () => _addDocument(initial: 'Garantie')),
          _quickAction(Icons.file_upload_outlined, 'Importer un fichier', _importFile),
        ]),
        const SizedBox(height: 25), _sectionTitle('À surveiller', 'Garanties arrivant bientôt'),
        const SizedBox(height: 10),
        if (expiring.isEmpty) _emptyInline('Aucune garantie à échéance dans les 60 prochains jours.') else ...expiring.take(3).map((d) => _documentTile(d, compact: true)),
        const SizedBox(height: 22), _sectionTitle('Récemment ajoutés', 'Tes derniers documents'),
        const SizedBox(height: 10),
        if (docs.isEmpty) _emptyInline('Ton coffre-fort est vide. Ajoute ton premier ticket ou document.') else ...docs.take(4).map(_documentTile),
      ]);
    });

  Widget _documents() => FutureBuilder<List<Map<String, Object?>>>(key: ValueKey('docs$_refresh$_category'), future: LocalStore.instance.all(category: _category), builder: (context, snap) => ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 120), children: [
    _header(subtitle: 'Tous tes justificatifs'), const SizedBox(height: 24), const Text('Documents', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: _ink, letterSpacing: -1)), const SizedBox(height: 14),
    SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: ['Tous', ...categories].map((c) => Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(c), selected: _category == c, onSelected: (_) => setState(() => _category = c), selectedColor: _mint, side: BorderSide(color: _category == c ? _mint : _line)))).toList())),
    const SizedBox(height: 16), if (snap.data?.isEmpty ?? true) _emptyInline('Aucun document dans cette catégorie.') else ...(snap.data ?? []).map(_documentTile),
  ]));

  Widget _searchPage() => FutureBuilder<List<Map<String, Object?>>>(key: ValueKey('search$_refresh$_query'), future: LocalStore.instance.all(query: _query), builder: (context, snap) => ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 120), children: [
    _header(subtitle: 'Retrouve un document'), const SizedBox(height: 24), const Text('Recherche', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: _ink, letterSpacing: -1)), const SizedBox(height: 14),
    TextField(decoration: const InputDecoration(hintText: 'Produit, magasin, mot-clé…', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => _query = v)), const SizedBox(height: 16),
    if (snap.data?.isEmpty ?? true) _emptyInline(_query.isEmpty ? 'Tes documents apparaîtront ici.' : 'Aucun résultat pour « $_query ».') else ...(snap.data ?? []).map(_documentTile),
  ]));

  Widget _settings() => ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 120), children: [
    _header(subtitle: 'Confidentialité et sauvegardes'), const SizedBox(height: 24), const Text('Réglages', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: _ink, letterSpacing: -1)), const SizedBox(height: 16),
    _glassCard(child: const Row(children: [Icon(Icons.phonelink_lock_outlined, color: _green, size: 27), SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Tes données restent ici', style: TextStyle(fontWeight: FontWeight.w700, color: _ink)), SizedBox(height: 3), Text('Aucun compte, aucun serveur, aucune synchronisation automatique.', style: TextStyle(color: _muted, fontSize: 12))]))])),
    const SizedBox(height: 16), _settingsTile(Icons.file_upload_outlined, 'Exporter une sauvegarde', 'Créer un fichier de sauvegarde sur ton appareil', _export),
    _settingsTile(Icons.file_download_outlined, 'Importer une sauvegarde', 'Restaurer un fichier Garde ça', _importBackup),
    _settingsTile(Icons.info_outline, 'À propos de Garde ça', 'Version 1.0.0 · Stockage local', () => showAboutDialog(context: context, applicationName: 'Garde ça', applicationVersion: '1.0.0', applicationLegalese: 'Tes documents restent sur ton appareil.')),
    const SizedBox(height: 16), const Text('Important : une sauvegarde exportée est un fichier contenant tes documents. Conserve-le dans un endroit sûr. La sauvegarde n’est pas chiffrée dans cette première version.', style: TextStyle(color: _muted, fontSize: 12, height: 1.45)),
  ]);

  Widget _glassCard({required Widget child}) => ClipRRect(borderRadius: BorderRadius.circular(26), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.white.withValues(alpha: .96), Colors.white.withValues(alpha: .72)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.circular(26), border: Border.all(color: Colors.white, width: 1.4), boxShadow: [BoxShadow(color: const Color(0xFF203D30).withValues(alpha: .05), blurRadius: 24, offset: const Offset(0, 10))]), child: child)));

  Widget _countChip(String name, int count) => Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7), decoration: BoxDecoration(color: _paper, borderRadius: BorderRadius.circular(20)), child: Text('$name  $count', style: const TextStyle(color: _green, fontSize: 11, fontWeight: FontWeight.w600)));
  Widget _sectionTitle(String title, String subtitle) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(color: _ink, fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -.3)), Text(subtitle, style: const TextStyle(color: _muted, fontSize: 11))]);
  Widget _quickAction(IconData icon, String label, VoidCallback action) => InkWell(onTap: action, borderRadius: BorderRadius.circular(20), child: _glassCard(child: Row(children: [Icon(icon, color: _green, size: 23), const SizedBox(width: 9), Expanded(child: Text(label, style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700)))])));
  Widget _emptyInline(String text) => Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .7), borderRadius: BorderRadius.circular(18), border: Border.all(color: _line)), child: Text(text, style: const TextStyle(color: _muted, fontSize: 13)));

  Widget _documentTile(Map<String, Object?> d, {bool compact = false}) {
    final category = (d['category'] ?? 'Autre').toString();
    final icon = switch (category) { 'Ticket' => Icons.receipt_long_outlined, 'Facture' => Icons.description_outlined, 'Garantie' => Icons.verified_outlined, 'Notice' => Icons.menu_book_outlined, _ => Icons.folder_outlined };
    final date = DateTime.tryParse((d['purchaseDate'] ?? d['createdAt'] ?? '').toString());
    return Padding(padding: const EdgeInsets.only(bottom: 9), child: Material(color: Colors.white.withValues(alpha: .78), borderRadius: BorderRadius.circular(19), child: InkWell(borderRadius: BorderRadius.circular(19), onTap: () => _showDetail(d), child: Container(padding: const EdgeInsets.all(13), decoration: BoxDecoration(borderRadius: BorderRadius.circular(19), border: Border.all(color: _line.withValues(alpha: .8))), child: Row(children: [Container(width: 44, height: 44, decoration: BoxDecoration(color: _mint, borderRadius: BorderRadius.circular(14)), child: Icon(icon, color: _green)), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text((d['title'] ?? 'Sans titre').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _ink, fontWeight: FontWeight.w700, fontSize: 13)), const SizedBox(height: 3), Text('${d['store'] ?? category} · ${date == null ? 'Date non précisée' : DateFormat('dd/MM/yyyy').format(date)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _muted, fontSize: 11))])), if (!compact && d['amount'] != null) Text('${(d['amount'] as num).toStringAsFixed(2)} €', style: const TextStyle(color: _green, fontWeight: FontWeight.w700, fontSize: 12)), const Icon(Icons.chevron_right, color: _muted)])))));
  }

  Widget _settingsTile(IconData icon, String title, String subtitle, VoidCallback action) => Padding(padding: const EdgeInsets.only(bottom: 9), child: ListTile(onTap: action, tileColor: Colors.white.withValues(alpha: .8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: _line)), leading: Icon(icon, color: _green), title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink, fontSize: 13)), subtitle: Text(subtitle, style: const TextStyle(color: _muted, fontSize: 11)), trailing: const Icon(Icons.chevron_right, color: _muted)));

  Future<void> _addDocument({String? initial}) async {
    final result = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => AddDocumentPage(initialCategory: initial)));
    if (result == true) _reload();
  }

  Future<void> _importFile() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'], withData: false);
    if (result == null || result.files.single.path == null) return;
    final path = result.files.single.path!;
    final ext = p.extension(path).toLowerCase();
    final saved = await LocalStore.instance.saveFile(path, extension: ext);
    if (!mounted) return;
    final title = p.basenameWithoutExtension(path);
    await LocalStore.instance.insert({'id': _uuid.v4(), 'title': title, 'category': ext == '.pdf' ? 'Facture' : 'Autre', 'store': '', 'amount': null, 'purchaseDate': DateTime.now().toIso8601String(), 'warrantyMonths': 0, 'filePath': saved, 'ocrText': '', 'createdAt': DateTime.now().toIso8601String()});
    _reload();
    _snack('Document importé.');
  }

  Future<void> _export() async {
    try {
      final content = await LocalStore.instance.exportBackup();
      final path = await FilePicker.platform.saveFile(dialogTitle: 'Enregistrer la sauvegarde Garde ça', fileName: 'garde_ca_sauvegarde_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.json', type: FileType.custom, allowedExtensions: ['json'], bytes: Uint8List.fromList(utf8.encode(content)));
      if (path != null && mounted) _snack('Sauvegarde exportée.');
    } catch (e) { if (mounted) _snack('Erreur lors de l’export : $e'); }
  }

  Future<void> _importBackup() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['json'], withData: true);
    if (result == null) return;
    try {
      final bytes = result.files.single.bytes ?? await File(result.files.single.path!).readAsBytes();
      final count = await LocalStore.instance.importBackup(utf8.decode(bytes));
      _reload();
      if (mounted) _snack('$count document(s) importé(s).');
    } catch (e) { if (mounted) _snack('Import impossible : $e'); }
  }

  Future<void> _showDetail(Map<String, Object?> d) async {
    await showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: Colors.transparent, builder: (ctx) => DocumentDetail(document: d, onDelete: () async { await LocalStore.instance.delete(d['id'].toString(), d['filePath'].toString()); if (ctx.mounted) Navigator.pop(ctx); _reload(); }, onEdit: () async { Navigator.pop(ctx); final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => AddDocumentPage(existing: d))); if (changed == true) _reload(); }));
  }

  void _snack(String text) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating)); }
}

class AddDocumentPage extends StatefulWidget {
  const AddDocumentPage({super.key, this.initialCategory, this.existing});
  final String? initialCategory;
  final Map<String, Object?>? existing;
  @override
  State<AddDocumentPage> createState() => _AddDocumentPageState();
}

class _AddDocumentPageState extends State<AddDocumentPage> {
  final _title = TextEditingController();
  final _store = TextEditingController();
  final _amount = TextEditingController();
  final _warranty = TextEditingController(text: '0');
  final _ocr = TextEditingController();
  String _category = 'Ticket';
  DateTime _date = DateTime.now();
  String? _filePath;
  bool _busy = false;
  bool _isPdf = false;
  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final d = widget.existing;
    if (d != null) {
      _title.text = (d['title'] ?? '').toString(); _store.text = (d['store'] ?? '').toString(); _amount.text = d['amount']?.toString() ?? ''; _warranty.text = (d['warrantyMonths'] ?? 0).toString(); _ocr.text = (d['ocrText'] ?? '').toString(); _category = (d['category'] ?? 'Autre').toString(); _date = DateTime.tryParse((d['purchaseDate'] ?? '').toString()) ?? DateTime.now(); _filePath = d['filePath']?.toString(); _isPdf = _filePath?.toLowerCase().endsWith('.pdf') ?? false;
    } else { _category = widget.initialCategory ?? 'Ticket'; }
  }
  @override
  void dispose() { _title.dispose(); _store.dispose(); _amount.dispose(); _warranty.dispose(); _ocr.dispose(); super.dispose(); }

  Future<void> _pickImage(ImageSource source) async {
    final picked = await ImagePicker().pickImage(source: source, imageQuality: 88, maxWidth: 2200);
    if (picked == null) return;
    await _processFile(picked.path);
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf'], withData: false);
    if (result?.files.single.path != null) { _filePath = await LocalStore.instance.saveFile(result!.files.single.path!, extension: '.pdf'); _isPdf = true; if (mounted) setState(() {}); }
  }

  Future<void> _processFile(String path) async {
    setState(() => _busy = true);
    try {
      final saved = await LocalStore.instance.saveFile(path);
      _filePath = saved; _isPdf = false;
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final result = await recognizer.processImage(InputImage.fromFilePath(saved));
        final text = result.text;
        _ocr.text = text;
        if (_title.text.trim().isEmpty) _title.text = _guessTitle(text);
        if (_store.text.trim().isEmpty) _store.text = _guessStore(text);
        if (_amount.text.trim().isEmpty) _amount.text = _guessAmount(text);
      } finally { await recognizer.close(); }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Fichier ajouté, lecture automatique indisponible : $e')));
    }
    if (mounted) setState(() => _busy = false);
  }

  String _guessTitle(String text) { final lines = text.split('\n').map((e) => e.trim()).where((e) => e.length > 2).toList(); return lines.isEmpty ? '' : lines.first; }
  String _guessStore(String text) { final lines = text.split('\n').map((e) => e.trim()).where((e) => e.length > 2).toList(); return lines.isEmpty ? '' : lines.first; }
  String _guessAmount(String text) { final matches = RegExp(r'(\d+[,.]\d{2})\s*€').allMatches(text).toList(); if (matches.isEmpty) return ''; return matches.last.group(1)!.replaceAll(',', '.'); }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _filePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ajoute un document et donne-lui un nom.'))); return;
    }
    final data = <String, Object?>{
      'id': widget.existing?['id'] ?? _uuid.v4(), 'title': _title.text.trim(), 'category': _category, 'store': _store.text.trim(),
      'amount': double.tryParse(_amount.text.replaceAll(',', '.')), 'purchaseDate': _date.toIso8601String(),
      'warrantyMonths': int.tryParse(_warranty.text) ?? 0, 'filePath': _filePath!, 'ocrText': _ocr.text,
      'createdAt': widget.existing?['createdAt'] ?? DateTime.now().toIso8601String(),
    };
    await LocalStore.instance.insert(data);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_editing ? 'Modifier le document' : 'Nouveau document'), leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))),
    body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 30), children: [
      Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: _mint.withValues(alpha: .65), borderRadius: BorderRadius.circular(22)), child: Row(children: [const Icon(Icons.lock_outline_rounded, color: _green, size: 24), const SizedBox(width: 12), const Expanded(child: Text('Le fichier est copié dans l’espace privé de l’application.', style: TextStyle(color: _green, fontSize: 12, fontWeight: FontWeight.w600)))])),
      const SizedBox(height: 18),
      if (_filePath == null) ...[
        Row(children: [Expanded(child: _sourceButton(Icons.camera_alt_outlined, 'Appareil photo', () => _pickImage(ImageSource.camera))), const SizedBox(width: 9), Expanded(child: _sourceButton(Icons.photo_library_outlined, 'Galerie', () => _pickImage(ImageSource.gallery)))]),
        const SizedBox(height: 9), _sourceButton(Icons.picture_as_pdf_outlined, 'Importer un PDF', _pickPdf),
      ] else Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: _line)), child: Row(children: [Icon(_isPdf ? Icons.picture_as_pdf : Icons.image_outlined, color: _green, size: 28), const SizedBox(width: 10), Expanded(child: Text(p.basename(_filePath!), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), IconButton(onPressed: () => setState(() { _filePath = null; _isPdf = false; }), icon: const Icon(Icons.close))])),
      if (_busy) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
      const SizedBox(height: 20), const Text('INFORMATIONS', style: TextStyle(color: _muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)), const SizedBox(height: 12),
      DropdownButtonFormField<String>(value: _category, decoration: const InputDecoration(labelText: 'Catégorie'), items: categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(), onChanged: (v) => setState(() => _category = v ?? 'Autre')),
      const SizedBox(height: 11), TextField(controller: _title, decoration: const InputDecoration(labelText: 'Nom du document *', hintText: 'Ex. Télévision Samsung')),
      const SizedBox(height: 11), TextField(controller: _store, decoration: const InputDecoration(labelText: 'Magasin / vendeur', hintText: 'Ex. Fnac')),
      const SizedBox(height: 11), Row(children: [Expanded(child: TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Montant (€)'))), const SizedBox(width: 10), Expanded(child: TextField(controller: _warranty, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Garantie (mois)')))]),
      const SizedBox(height: 11), OutlinedButton.icon(onPressed: () async { final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime(2100), locale: const Locale('fr')); if (d != null) setState(() => _date = d); }, icon: const Icon(Icons.calendar_today_outlined), label: Text('Date d’achat : ${DateFormat('dd/MM/yyyy').format(_date)}')),
      const SizedBox(height: 18), Row(children: [const Expanded(child: Text('Texte reconnu (modifiable)', style: TextStyle(color: _ink, fontWeight: FontWeight.w700))), TextButton.icon(onPressed: _filePath == null || _isPdf || _busy ? null : () async { await _processFile(_filePath!); }, icon: const Icon(Icons.refresh, size: 16), label: const Text('Relire'))]),
      TextField(controller: _ocr, maxLines: 5, decoration: const InputDecoration(hintText: 'Le texte extrait du ticket apparaîtra ici…')),
      const SizedBox(height: 22), FilledButton.icon(onPressed: _busy ? null : _save, style: FilledButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 16)), icon: const Icon(Icons.check_rounded), label: Text(_editing ? 'Enregistrer les modifications' : 'Enregistrer dans Garde ça')),
    ]),
  );

  Widget _sourceButton(IconData icon, String label, VoidCallback action) => OutlinedButton.icon(onPressed: _busy ? null : action, style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15), foregroundColor: _green, side: const BorderSide(color: _line), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17))), icon: Icon(icon), label: Text(label));
}

class DocumentDetail extends StatelessWidget {
  const DocumentDetail({super.key, required this.document, required this.onDelete, required this.onEdit});
  final Map<String, Object?> document;
  final VoidCallback onDelete;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final path = document['filePath']?.toString() ?? '';
    final isPdf = path.toLowerCase().endsWith('.pdf');
    final date = DateTime.tryParse((document['purchaseDate'] ?? '').toString());
    final months = (document['warrantyMonths'] as int?) ?? 0;
    DateTime? end;
    if (date != null && months > 0) end = DateTime(date.year, date.month + months, date.day);
    return Container(decoration: const BoxDecoration(color: _paper, borderRadius: BorderRadius.vertical(top: Radius.circular(28))), child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 24), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(4)))), const SizedBox(height: 18),
      Row(children: [Expanded(child: Text((document['title'] ?? 'Document').toString(), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: _ink))), IconButton(onPressed: onEdit, icon: const Icon(Icons.edit_outlined)), IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline, color: Colors.redAccent))]),
      Text('${document['category']} · ${document['store'] ?? 'Sans magasin'}', style: const TextStyle(color: _muted)), const SizedBox(height: 14),
      if (path.isNotEmpty && !isPdf && File(path).existsSync()) ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.file(File(path), height: 190, width: double.infinity, fit: BoxFit.cover)) else Container(height: 90, decoration: BoxDecoration(color: _mint, borderRadius: BorderRadius.circular(18)), child: Center(child: Icon(isPdf ? Icons.picture_as_pdf_outlined : Icons.description_outlined, color: _green, size: 38))),
      const SizedBox(height: 14), _detailLine('Date d’achat', date == null ? 'Non renseignée' : DateFormat('dd/MM/yyyy').format(date)),
      _detailLine('Montant', document['amount'] == null ? 'Non renseigné' : '${(document['amount'] as num).toStringAsFixed(2)} €'),
      _detailLine('Garantie', months == 0 ? 'Non renseignée' : '$months mois'),
      if (end != null) _detailLine('Fin estimée de garantie', DateFormat('dd/MM/yyyy').format(end)),
      if ((document['ocrText'] ?? '').toString().isNotEmpty) ...[const SizedBox(height: 12), const Text('TEXTE RECONNU', style: TextStyle(color: _muted, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)), const SizedBox(height: 6), Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: Text(document['ocrText'].toString(), maxLines: 5, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: _ink)))],
      const SizedBox(height: 12),
    ]))));
  }
  Widget _detailLine(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(label, style: const TextStyle(color: _muted, fontSize: 12)), Text(value, style: const TextStyle(color: _ink, fontWeight: FontWeight.w700, fontSize: 12))]));
}

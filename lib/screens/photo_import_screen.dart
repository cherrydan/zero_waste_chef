import 'dart:convert';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Beta strings are kept here so generated localization files stay untouched.
String photoText(BuildContext context, String en, String ru, String es) {
  switch (Localizations.localeOf(context).languageCode) {
    case 'ru':
      return ru;
    case 'es':
      return es;
    default:
      return en;
  }
}

class PhotoImportScreen extends StatefulWidget {
  const PhotoImportScreen({
    super.key,
    required this.auth,
    required this.apiBase,
    this.recoveredFile,
  });
  final FirebaseAuth auth;
  final String apiBase;
  final XFile? recoveredFile;
  static const pendingOwnerKey = 'photo_picker_pending_owner_v1';

  // Call once at startup. Recovery never sends a photo to the server.
  static Future<XFile?> recover(FirebaseAuth auth) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(pendingOwnerKey);
    final response = await ImagePicker().retrieveLostData();
    await prefs.remove(pendingOwnerKey);
    if (owner == null || owner != auth.currentUser?.uid) {
      return null;
    }
    final files = response.files;
    return files == null || files.isEmpty ? null : files.first;
  }

  @override
  State<PhotoImportScreen> createState() => _PhotoImportScreenState();
}

class _PhotoImportScreenState extends State<PhotoImportScreen> {
  late final String? _owner;
  Uint8List? _photo;
  bool _busy = false;
  bool _quotaLoading = true;
  bool _groupAvailable = false;
  int? _remaining;
  int _limit = 3;
  String? _error;
  bool _recognized = false;
  final List<TextEditingController> _names = [];
  final List<bool> _selected = [];

  bool get _sameUser =>
      mounted && _owner != null && widget.auth.currentUser?.uid == _owner;
  String t(String en, String ru, String es) => photoText(context, en, ru, es);

  @override
  void initState() {
    super.initState();
    _owner = widget.auth.currentUser?.uid;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        return;
      }
      await _loadQuota();
      if (_sameUser && widget.recoveredFile != null) {
        await _prepare(widget.recoveredFile!);
      }
    });
  }

  @override
  void dispose() {
    for (final controller in _names) {
      controller.dispose();
    }
    super.dispose();
  }

  void _clearNames() {
    for (final controller in _names) {
      controller.dispose();
    }
    _names.clear();
    _selected.clear();
    _recognized = false;
  }

  Future<Map<String, String>> _headers() async {
    final user = widget.auth.currentUser;
    if (user == null || user.uid != _owner) {
      throw StateError('AUTH');
    }
    final token = await user.getIdToken();
    if (!_sameUser || token == null) {
      throw StateError('AUTH');
    }
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
  }

  Future<void> _loadQuota() async {
    if (!_sameUser) {
      return;
    }
    setState(() => _quotaLoading = true);
    try {
      final response = await http
          .get(
            Uri.parse('${widget.apiBase}/photo-quota'),
            headers: await _headers(),
          )
          .timeout(const Duration(seconds: 20));
      if (!_sameUser) {
        return;
      }
      if (response.statusCode != 200) {
        throw StateError('QUOTA');
      }
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      setState(() {
        _remaining = (data['remaining'] as num).toInt();
        _limit = (data['limit'] as num).toInt();
        _groupAvailable = data['group_available'] == true;
        _error = null;
      });
    } catch (_) {
      if (_sameUser) {
        setState(() {
          _remaining = null;
          _error = t(
            'Could not load photo allowance. Check your connection and access.',
            'Не удалось загрузить лимит фото. Проверь подключение и доступ.',
            'No se pudo cargar el límite de fotos. Comprueba la conexión y el acceso.',
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _quotaLoading = false);
      }
    }
  }

  Future<void> _pick(ImageSource source) async {
    if (_busy || !_sameUser) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_sameUser) {
        return;
      }
      await prefs.setString(PhotoImportScreen.pendingOwnerKey, _owner!);
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 75,
        requestFullMetadata: false,
      );
      await prefs.remove(PhotoImportScreen.pendingOwnerKey);
      if (_sameUser && file != null) {
        await _prepare(file);
      }
    } catch (_) {
      if (_sameUser) {
        setState(
          () => _error = t(
            'Could not open this photo. Try the gallery or another image.',
            'Не удалось открыть фото. Попробуй галерею или другое изображение.',
            'No se pudo abrir la foto. Prueba la galería u otra imagen.',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _prepare(XFile file) async {
    if (!_sameUser) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (await file.length() > 15 * 1024 * 1024) {
        throw StateError('SIZE');
      }
      final bytes = await file.readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      ui.Image? image;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        if (descriptor.width * descriptor.height > 40000000) {
          throw StateError('SIZE');
        }
        final longest = descriptor.width > descriptor.height
            ? descriptor.width
            : descriptor.height;
        final scale = longest > 1024 ? 1024 / longest : 1.0;
        codec = await descriptor.instantiateCodec(
          targetWidth: (descriptor.width * scale)
              .round()
              .clamp(1, 1024)
              .toInt(),
          targetHeight: (descriptor.height * scale)
              .round()
              .clamp(1, 1024)
              .toInt(),
        );
        image = (await codec.getNextFrame()).image;
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null || data.lengthInBytes > 3 * 1024 * 1024) {
          throw StateError('SIZE');
        }
        if (!_sameUser) {
          return;
        }
        setState(() {
          _clearNames();
          _photo = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        });
      } finally {
        image?.dispose();
        codec?.dispose();
        descriptor?.dispose();
        buffer.dispose();
      }
    } catch (_) {
      if (_sameUser) {
        setState(
          () => _error = t(
            'Could not prepare this image. Choose a smaller JPEG or PNG photo.',
            'Не удалось подготовить изображение. Выбери фото JPEG или PNG поменьше.',
            'No se pudo preparar la imagen. Elige una foto JPEG o PNG más pequeña.',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _requestError(int? status) {
    if (status == 429) {
      return t(
        'Photo limit reached. Try tomorrow (UTC).',
        'Лимит распознавания исчерпан. Попробуй завтра (UTC).',
        'Límite de fotos alcanzado. Prueba mañana (UTC).',
      );
    }
    if (status == 401 || status == 403) {
      return t(
        'Sign in again and check beta access.',
        'Войди заново и проверь доступ к тестированию.',
        'Vuelve a iniciar sesión y comprueba el acceso a la beta.',
      );
    }
    if (status == 400 || status == 413) {
      return t(
        'This image was rejected. Choose another photo.',
        'Изображение не принято. Выбери другое фото.',
        'Imagen rechazada. Elige otra foto.',
      );
    }
    return t(
      'Recognition failed. An attempt may have been used. Retry only when you are ready.',
      'Распознавание не удалось. Попытка могла быть списана. Повторный запуск — только по твоей кнопке.',
      'No se pudo reconocer la foto. Puede haberse consumido un intento. Vuelve a intentarlo cuando quieras.',
    );
  }

  Future<void> _recognize() async {
    if (_busy || !_sameUser || _photo == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? failure;
    try {
      final lang = Localizations.localeOf(context).languageCode;
      final response = await http
          .post(
            Uri.parse('${widget.apiBase}/recognize-photo'),
            headers: await _headers(),
            body: jsonEncode({
              'image_base64': base64Encode(_photo!),
              'language': ['en', 'ru', 'es'].contains(lang) ? lang : 'en',
            }),
          )
          .timeout(const Duration(seconds: 60));
      if (!_sameUser) {
        return;
      }
      if (response.statusCode != 200) {
        failure = _requestError(response.statusCode);
      } else {
        final data =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        final items = (data['items'] as List).cast<String>();
        if (items.length > 30 ||
            items.any((s) => s.trim().isEmpty || s.length > 80)) {
          throw const FormatException('Invalid items');
        }
        setState(() {
          _clearNames();
          _names.addAll(items.map((s) => TextEditingController(text: s)));
          _selected.addAll(List<bool>.filled(items.length, true));
          _recognized = true;
        });
      }
    } catch (_) {
      if (_sameUser) {
        failure = _requestError(null);
      }
    } finally {
      if (_sameUser) {
        await _loadQuota();
        if (_sameUser) {
          setState(() {
            _busy = false;
            if (failure != null) {
              _error = failure;
            }
          });
        }
      } else if (mounted) {
        setState(() {
          _busy = false;
          _error = t(
            'Account changed. Close this screen.',
            'Аккаунт изменился. Закрой этот экран.',
            'La cuenta ha cambiado. Cierra esta pantalla.',
          );
        });
      }
    }
  }

  void _confirm() {
    if (!_sameUser) {
      return;
    }
    final names = <String>[];
    final seen = <String>{};
    for (var i = 0; i < _names.length; i++) {
      if (!_selected[i]) {
        continue;
      }
      final name = _names[i].text.trim();
      if (name.isEmpty || name.length > 80) {
        setState(
          () => _error = t(
            'Enter a name for each selected product (1–80 characters).',
            'Заполни названия выбранных продуктов (1–80 символов).',
            'Escribe el nombre de cada producto seleccionado (1–80 caracteres).',
          ),
        );
        return;
      }
      if (seen.add(name.toLowerCase())) {
        names.add(name);
      }
    }
    if (names.isNotEmpty) {
      Navigator.of(context).pop(names);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canRecognize =
        _sameUser &&
        !_busy &&
        !_quotaLoading &&
        _photo != null &&
        (_remaining ?? 0) > 0 &&
        _groupAvailable;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          t(
            'Products from a photo',
            'Продукты по фото',
            'Productos de una foto',
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              t(
                'Take a photo of visible products at home. Check the names before adding them.',
                'Сфотографируй видимые продукты дома. Перед добавлением проверь названия.',
                'Fotografía los productos visibles en casa. Revisa los nombres antes de añadirlos.',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(t('Camera', 'Камера', 'Cámara')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(t('Gallery', 'Галерея', 'Galería')),
                ),
              ],
            ),
            if (_photo != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 220,
                child: Image.memory(_photo!, fit: BoxFit.contain),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              t(
                '“Recognize” sends this photo through our server to OpenAI. We do not save the photo in our database. AI can make mistakes; expiry dates and food safety cannot be determined from this photo.',
                'Кнопка «Распознать» отправит фото через наш сервер в OpenAI. Мы не сохраняем фото в своей базе. ИИ может ошибаться: срок годности и безопасность еды по фото не определяются.',
                '«Reconocer» envía la foto a OpenAI a través de nuestro servidor. No guardamos la foto en nuestra base de datos. La IA puede equivocarse; la foto no determina la caducidad ni la seguridad de los alimentos.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              t(
                'Separate photo allowance: ${_remaining ?? '—'} / $_limit. Resets at 00:00 UTC. Failed recognition attempts also count.',
                'Отдельный лимит фото: ${_remaining ?? '—'} / $_limit. Обновление в 00:00 UTC. Неудачные попытки распознавания тоже учитываются.',
                'Límite de fotos independiente: ${_remaining ?? '—'} / $_limit. Se renueva a las 00:00 UTC. Los intentos fallidos también cuentan.',
              ),
            ),
            if (_remaining != null && !_groupAvailable && !_quotaLoading)
              Text(
                t(
                  'The group photo allowance is exhausted today.',
                  'Общий лимит фото группы на сегодня исчерпан.',
                  'El límite de fotos del grupo se ha agotado hoy.',
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (!_quotaLoading)
              TextButton(
                onPressed: _busy ? null : _loadQuota,
                child: Text(
                  t('Reload allowance', 'Обновить лимит', 'Actualizar límite'),
                ),
              ),
            if (_busy || _quotaLoading)
              const Padding(
                padding: EdgeInsets.all(12),
                child: LinearProgressIndicator(),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: canRecognize ? _recognize : null,
              icon: const Icon(Icons.auto_awesome),
              label: Text(t('Recognize', 'Распознать', 'Reconocer')),
            ),
            if (_recognized) ...[
              const SizedBox(height: 20),
              Text(
                _names.isEmpty
                    ? t(
                        'No products confidently recognized. Try another angle.',
                        'Продукты не распознаны уверенно. Попробуй другой ракурс.',
                        'No se reconocieron productos con confianza. Prueba otro ángulo.',
                      )
                    : t(
                        'Correct names and uncheck unwanted items. Products are added without an expiry date.',
                        'Исправь названия и убери лишние галочки. Продукты добавятся без даты годности.',
                        'Corrige los nombres y desmarca lo que no quieras. Los productos se añaden sin fecha de caducidad.',
                      ),
              ),
              for (var i = 0; i < _names.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _selected[i],
                        onChanged: _busy
                            ? null
                            : (value) =>
                                  setState(() => _selected[i] = value ?? false),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _names[i],
                          enabled: !_busy,
                          maxLength: 80,
                          decoration: InputDecoration(
                            counterText: '',
                            labelText: t('Product', 'Продукт', 'Producto'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_names.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: FilledButton(
                    onPressed: !_busy && _sameUser && _selected.any((s) => s)
                        ? _confirm
                        : null,
                    child: Text(
                      t(
                        'Add selected to fridge',
                        'Добавить выбранное в холодильник',
                        'Añadir seleccionados a la nevera',
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

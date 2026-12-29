import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../models/gift.dart';
import '../providers/auth_providers.dart';
import '../providers/gifts_providers.dart';
import '../providers/partner_wishes_provider.dart';
import '../services/cloudinary_service.dart';
import '../utils/date_format.dart';
import '../widgets/sticker.dart';

/// Matches the categories used elsewhere in the app; emoji prefixes are
/// part of the stored value, not just decoration.
const kGiftCategories = <String>[
  '👗 Fashion & Clothing',
  '👜 Bags & Accessories',
  '💄 Beauty & Fragrance',
  '🍫 Food & Treats',
  '📱 Tech & Gadgets',
  '🏠 Home & Living',
  '🎮 Gaming & Entertainment',
  '📚 Books & Hobbies',
  '🏋️ Sports & Fitness',
  '🎟️ Experience',
  '💳 Gift Card / Money',
  '🎁 Something Else',
];

const _visibilityLabels = {
  GiftVisibility.onPairing: "as soon as we're paired",
  GiftVisibility.onDate: 'on a set date',
  GiftVisibility.manual: 'manually',
};

class AddEditGiftScreen extends ConsumerStatefulWidget {
  const AddEditGiftScreen({super.key, this.existing});

  /// When provided, the form edits this gift instead of creating a new one.
  final Gift? existing;

  @override
  ConsumerState<AddEditGiftScreen> createState() => _AddEditGiftScreenState();
}

class _AddEditGiftScreenState extends ConsumerState<AddEditGiftScreen> {
  late final _titleController = TextEditingController(
    text: widget.existing?.title ?? '',
  );
  late final _priceController = TextEditingController(text: _initialPriceText());
  late final _linkController = TextEditingController(
    text: widget.existing?.link ?? '',
  );
  late final _hintController = TextEditingController(
    text: widget.existing?.hint ?? '',
  );

  late String? _category = _initialCategory();
  late String _currency = widget.existing?.currency ?? 'TND';

  late GiftVisibility _visibility =
      widget.existing?.visibility ?? GiftVisibility.onPairing;
  late DateTime? _unlockAt = widget.existing?.unlockAt;

  String? _categoryError;
  String? _priceError;
  String? _dateError;

  /// New wishes start with category/price genuinely blank, forcing a
  /// conscious choice. Wishes saved before category/price were required
  /// fields would otherwise come back null/0 here and immediately show a
  /// validation error the moment the user opens them to tweak something
  /// unrelated (e.g. just the title) — so an *existing* wish missing this
  /// data is pre-filled with a reasonable fallback instead, and the user is
  /// free to leave it as-is or correct it.
  String? _initialCategory() {
    final existing = widget.existing;
    if (existing == null) return null;
    if (kGiftCategories.contains(existing.category)) return existing.category;
    return kGiftCategories.last; // "🎁 Something Else" — the catch-all bucket
  }

  String _initialPriceText() {
    final existing = widget.existing;
    if (existing == null) return '';
    if (existing.price > 0) return existing.price.toStringAsFixed(2);
    // Same rationale as _initialCategory: 0 is already how the rest of the
    // app treats "no price recorded" (see the AI prompt's price<=0 branch),
    // so prefilling it here is just making that existing sentinel visible
    // and valid, not inventing new data.
    return '0.00';
  }

  /// Newly-picked local photo, if the user chose a new one this session.
  XFile? _newPhoto;

  /// The gift's photo as it exists in Firestore today — preserved on save
  /// unless [_newPhoto] is picked and successfully uploaded.
  late final String? _existingPhotoUrl = widget.existing?.photoUrl;

  bool _saving = false;
  bool _deleting = false;
  bool _revealing = false;
  bool _uploadingPhoto = false;

  bool get _busy => _saving || _deleting || _revealing;

  /// Whether "Reveal now" applies. Based on the *saved* visibility, since the
  /// button acts on the stored wish, not on unsaved form changes.
  late bool _canReveal =
      widget.existing?.visibility == GiftVisibility.manual &&
      !widget.existing!.revealedManually;

  /// Firestore writes only complete once the server confirms them, so while
  /// offline they never do. Stop waiting after this long.
  static const _writeTimeout = Duration(seconds: 15);

  @override
  void dispose() {
    _titleController.dispose();
    _priceController.dispose();
    _linkController.dispose();
    _hintController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (file != null) setState(() => _newPhoto = file);
  }

  Future<void> _pickUnlockDate() async {
    final now = DateTime.now();
    final current = _unlockAt;
    final picked = await showDatePicker(
      context: context,
      // The picker asserts that initialDate isn't before firstDate, which a
      // wish that has already unlocked would violate.
      initialDate: current == null || current.isBefore(now) ? now : current,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365 * 3)),
    );
    if (picked != null) {
      setState(() {
        _unlockAt = picked;
        _dateError = null;
      });
    }
  }

  /// Returns the parsed price, or null if any field is invalid.
  double? _validate() {
    final categoryValid = _category != null && _category!.isNotEmpty;
    final priceText = _priceController.text.trim();
    // Accept a decimal comma: "12,5" means 12.5.
    final price = double.tryParse(priceText.replaceAll(',', '.'));
    // tryParse also accepts "NaN" and "Infinity".
    final priceValid = price != null && price.isFinite && price >= 0;
    // An onDate wish without a date would stay locked forever.
    final dateValid =
        _visibility != GiftVisibility.onDate || _unlockAt != null;

    setState(() {
      _categoryError = categoryValid ? null : 'Pick a category';
      _priceError = priceValid ? null : 'Enter a price (0 if unknown)';
      _dateError = dateValid ? null : 'Pick a date';
    });

    return categoryValid && priceValid && dateValid ? price : null;
  }

  /// Runs one Firestore write, reporting any failure in a snackbar. Returns
  /// whether it was confirmed. Uses a messenger captured up front so the
  /// message still appears if the user has left the screen meanwhile.
  Future<bool> _tryWrite(
    ScaffoldMessengerState messenger,
    Future<void> Function() write, {
    required String failureMessage,
  }) async {
    try {
      await write().timeout(_writeTimeout);
      return true;
    } on TimeoutException {
      // Not a definite failure: Firestore keeps the write queued.
      _showMessage(
        messenger,
        'No response yet — this may still go through once you\'re online. '
        'Check your list before trying again.',
      );
      return false;
    } catch (e) {
      developer.log('Wish write failed: $e', name: 'GiftQuest');
      _showMessage(messenger, failureMessage);
      return false;
    }
  }

  void _showMessage(ScaffoldMessengerState messenger, String text) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// The signed-in uid, or null after telling the user they're signed out.
  String? _requireUid(ScaffoldMessengerState messenger) {
    final uid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (uid == null) {
      _showMessage(messenger, "You're signed out. Log in and try again.");
    }
    return uid;
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty || _busy) return;

    final price = _validate();
    if (price == null) return;

    final messenger = ScaffoldMessenger.of(context);
    final uid = _requireUid(messenger);
    if (uid == null) return;
    final repo = ref.read(giftsRepositoryProvider);
    final worker = ref.read(aiGameClientProvider);

    // Everything the write needs is read before the first await: the
    // controllers are disposed if the user leaves during the photo upload.
    final category = _category!;
    final currency = _currency;
    final link = _linkController.text.trim();
    final hint = _hintController.text.trim();
    final visibility = _visibility;
    final existing = widget.existing;
    final unlockAt = visibility == GiftVisibility.onDate ? _unlockAt : null;

    setState(() => _saving = true);

    // Upload a freshly-picked photo, but never let a failed upload wipe out
    // a photo that was already saved — fall back to the existing URL.
    var photoUrl = _existingPhotoUrl;
    var photoFailed = false;
    if (_newPhoto != null) {
      setState(() => _uploadingPhoto = true);
      final uploaded = await CloudinaryService().uploadImage(_newPhoto!);
      if (uploaded != null) {
        photoUrl = uploaded;
      } else {
        photoFailed = true;
      }
      if (mounted) setState(() => _uploadingPhoto = false);
    }

    final saved = await _tryWrite(messenger, () async {
      if (existing == null) {
        final id = await repo.addGift(
          userId: uid,
          title: title,
          category: category,
          price: price,
          currency: currency,
          link: link,
          hint: hint,
          photoUrl: photoUrl,
          visibility: visibility,
          unlockAt: unlockAt,
        );
        // In here, so it also happens if the write finishes after the timeout.
        unawaited(worker.wishAdded(id));
      } else {
        await repo.updateGift(
          userId: uid,
          giftId: existing.id,
          title: title,
          category: category,
          price: price,
          currency: currency,
          link: link,
          hint: hint,
          photoUrl: photoUrl,
          visibility: visibility,
          unlockAt: unlockAt,
        );
      }
    }, failureMessage: "Couldn't save your wish. Try again.");

    if (saved && photoFailed) {
      _showMessage(messenger, "Wish saved, but the photo didn't upload.");
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) Navigator.of(context).pop();
  }

  /// Unlocks a saved `manual` wish for the partner. Stays on the screen so
  /// unsaved edits in the form aren't lost.
  Future<void> _revealNow() async {
    final existing = widget.existing;
    if (existing == null || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final uid = _requireUid(messenger);
    if (uid == null) return;
    final repo = ref.read(giftsRepositoryProvider);
    final worker = ref.read(aiGameClientProvider);

    setState(() => _revealing = true);
    final revealed = await _tryWrite(messenger, () async {
      await repo.revealNow(userId: uid, giftId: existing.id);
      unawaited(worker.wishAdded(existing.id));
    }, failureMessage: "Couldn't reveal this wish. Try again.");
    if (revealed) {
      _showMessage(messenger, 'Revealed — your partner can guess it now.');
    }
    if (!mounted) return;
    setState(() {
      _revealing = false;
      if (revealed) _canReveal = false;
    });
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final uid = _requireUid(messenger);
    if (uid == null) return;
    final repo = ref.read(giftsRepositoryProvider);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete wish?'),
        content: Text("This removes '${existing.title}' from your wishlist."),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              'Delete',
              style: TextStyle(color: Theme.of(dialogContext).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    final deleted = await _tryWrite(
      messenger,
      () => repo.deleteGift(userId: uid, giftId: existing.id),
      failureMessage: "Couldn't delete your wish. Try again.",
    );
    if (!mounted) return;
    setState(() => _deleting = false);
    if (deleted) Navigator.of(context).pop();
  }

  ImageProvider? get _photoImage {
    if (_newPhoto != null) return FileImage(File(_newPhoto!.path));
    if (_existingPhotoUrl?.isNotEmpty ?? false) {
      return NetworkImage(_existingPhotoUrl!);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isEditing = widget.existing != null;

    return Scaffold(
      appBar: AppBar(title: Text(isEditing ? 'edit wish' : 'add wish')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DashedPhotoBox(
                image: _photoImage,
                onTap: _uploadingPhoto ? () {} : _pickPhoto,
                label: _uploadingPhoto ? 'uploading…' : 'add a photo',
              ),
              const SizedBox(height: 24),
              _FieldLabel('TITLE'),
              const SizedBox(height: 8),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(hintText: 'What do you wish for?'),
                autofocus: !isEditing,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  _FieldLabel('HINT FOR THE AI'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'your partner sees this only if they win',
                      textAlign: TextAlign.end,
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _hintController,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'A clue the AI uses to answer questions',
                ),
              ),
              const SizedBox(height: 20),
              _FieldLabel('CATEGORY'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: InputDecoration(errorText: _categoryError),
                hint: const Text('Select a category'),
                isExpanded: true,
                items: [
                  for (final c in kGiftCategories)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (value) => setState(() {
                  _category = value;
                  _categoryError = null;
                }),
              ),
              const SizedBox(height: 20),
              _FieldLabel('PRICE'),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _priceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(errorText: _priceError),
                      onChanged: (_) {
                        if (_priceError != null) setState(() => _priceError = null);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 96,
                    child: DropdownButtonFormField<String>(
                      initialValue: _currency,
                      isExpanded: true,
                      items: [
                        for (final c in kCurrencyCodes)
                          DropdownMenuItem(value: c, child: Text(c)),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _currency = value);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _FieldLabel('LINK (OPTIONAL)'),
              const SizedBox(height: 8),
              TextField(
                controller: _linkController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(hintText: 'Where to find it'),
              ),
              const SizedBox(height: 20),
              _FieldLabel('GUESSABLE'),
              const SizedBox(height: 8),
              DropdownButtonFormField<GiftVisibility>(
                initialValue: _visibility,
                isExpanded: true,
                items: [
                  for (final v in GiftVisibility.values)
                    DropdownMenuItem(value: v, child: Text(_visibilityLabels[v]!)),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _visibility = value);
                },
              ),
              if (_visibility == GiftVisibility.onDate) ...[
                const SizedBox(height: 12),
                InkWell(
                  onTap: _pickUnlockDate,
                  borderRadius: BorderRadius.circular(28),
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: 'Unlocks on',
                      errorText: _dateError,
                    ),
                    child: Text(
                      _unlockAt != null
                          ? formatShortDate(_unlockAt!)
                          : 'Choose a date',
                    ),
                  ),
                ),
              ],
              if (_canReveal && _visibility == GiftVisibility.manual) ...[
                const SizedBox(height: 12),
                StickerButton(
                  label: 'Reveal now',
                  onPressed: _busy ? null : _revealNow,
                  isLoading: _revealing,
                  variant: StickerButtonVariant.secondary,
                ),
              ],
              const SizedBox(height: 28),
              if (_uploadingPhoto) ...[
                Text(
                  'Uploading photo…',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
              ],
              StickerButton(
                label: 'save wish',
                onPressed: _titleController.text.trim().isEmpty || _busy
                    ? null
                    : _save,
                isLoading: _saving,
              ),
              if (isEditing) ...[
                const SizedBox(height: 12),
                StickerButton(
                  label: 'delete wish',
                  onPressed: _busy ? null : _delete,
                  isLoading: _deleting,
                  variant: StickerButtonVariant.outline,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: scheme.onSurfaceVariant,
        letterSpacing: 1.5,
      ),
    );
  }
}

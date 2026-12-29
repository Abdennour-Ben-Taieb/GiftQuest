import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../models/user_profile.dart';
import '../providers/auth_providers.dart';
import '../utils/profile_changes.dart';
import '../widgets/sticker.dart';

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key, required this.profile});

  /// Fills the form once. Later updates of the profile are ignored, so they
  /// can't overwrite what the user is typing.
  final UserProfile profile;

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  static const _maxNameLength = 40;

  /// Firestore writes only complete once the server confirms them, so while
  /// offline they never do. Stop waiting after this long.
  static const _writeTimeout = Duration(seconds: 15);
  static const _uploadTimeout = Duration(seconds: 30);
  static const _slowUploadAfter = Duration(seconds: 8);

  late final _nameController = TextEditingController(text: widget.profile.name);
  late final _nicknameController = TextEditingController(
    text: widget.profile.nickname,
  );

  /// What the form is compared with to find the changes.
  late ProfileFields _saved = (
    name: widget.profile.name,
    nickname: widget.profile.nickname,
    photoUrl: widget.profile.photoUrl,
  );

  /// The photo to save, or null for none. While [_needsUpload], still the
  /// saved one, which stays if the upload fails.
  late String? _photoUrl = widget.profile.photoUrl;

  /// The photo picked on this screen, for the preview.
  XFile? _pickedPhoto;
  bool _needsUpload = false;

  bool _saving = false;
  bool _uploading = false;
  bool _uploadIsSlow = false;
  Timer? _slowUploadTimer;

  /// Why the last save left the screen open. Shown until the user changes
  /// something or saves again.
  ({String text, bool isError})? _notice;
  final _noticeKey = GlobalKey();

  @override
  void dispose() {
    _slowUploadTimer?.cancel();
    _nameController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  ProfileFields get _form => (
    name: _nameController.text.trim(),
    nickname: _nicknameController.text.trim(),
    photoUrl: _photoUrl,
  );

  bool get _changed =>
      _needsUpload || changedProfileFields(_saved, _form).isNotEmpty;

  bool get _canSave =>
      !_saving && _changed && _form.name.isNotEmpty && _form.nickname.isNotEmpty;

  ImageProvider? get _photoImage {
    if (_pickedPhoto != null) return FileImage(File(_pickedPhoto!.path));
    if (_photoUrl?.isNotEmpty ?? false) return NetworkImage(_photoUrl!);
    return null;
  }

  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (file == null || !mounted) return;
    setState(() {
      _pickedPhoto = file;
      _needsUpload = true;
      _notice = null;
      _photoUrl = _saved.photoUrl;
    });
  }

  void _removePhoto() => setState(() {
    _pickedPhoto = null;
    _needsUpload = false;
    _photoUrl = null;
    _notice = null;
  });

  void _onTyped(String _) => setState(() => _notice = null);

  void _showMessage(ScaffoldMessengerState messenger, String text) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Ends a save that didn't work out: with a card on the screen, or a snackbar
  /// if the screen is gone.
  void _stayOpen(
    ScaffoldMessengerState messenger,
    String text, {
    bool isError = true,
  }) {
    if (!mounted) {
      _showMessage(messenger, text);
      return;
    }
    setState(() {
      _saving = false;
      _notice = (text: text, isError: isError);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNotice());
  }

  /// Each policy scrolls only if the card is cut off on that side.
  Future<void> _scrollToNotice() async {
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      final card = _noticeKey.currentContext;
      if (card == null || !card.mounted) return;
      await Scrollable.ensureVisible(
        card,
        duration: const Duration(milliseconds: 200),
        alignmentPolicy: policy,
      );
    }
  }

  void _startUploadStatus() {
    setState(() {
      _uploading = true;
      _uploadIsSlow = false;
    });
    _slowUploadTimer = Timer(_slowUploadAfter, () {
      if (mounted) setState(() => _uploadIsSlow = true);
    });
  }

  void _endUploadStatus() {
    _slowUploadTimer?.cancel();
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _save() async {
    if (!_canSave) return;

    // Everything is read before the first await, and the messenger is kept so
    // that the message still appears if the screen is gone by then.
    final messenger = ScaffoldMessenger.of(context);
    final uid = widget.profile.uid;
    if (ref.read(firebaseAuthProvider).currentUser?.uid != uid) {
      _stayOpen(messenger, "You're signed out. Log in and try again.");
      return;
    }
    final users = ref.read(userRepositoryProvider);
    final cloudinary = ref.read(cloudinaryServiceProvider);
    final before = _saved;
    var after = _form;
    final photo = _needsUpload ? _pickedPhoto : null;

    setState(() {
      _saving = true;
      _notice = null;
    });

    var photoFailed = false;
    if (photo != null) {
      _startUploadStatus();
      final url = await cloudinary
          .uploadImage(photo)
          .timeout(_uploadTimeout, onTimeout: () => null);
      _endUploadStatus();
      if (url == null) {
        photoFailed = true;
      } else {
        after = (name: after.name, nickname: after.nickname, photoUrl: url);
        // Kept, so that trying again doesn't upload it twice.
        if (mounted) {
          setState(() {
            _photoUrl = url;
            _needsUpload = false;
          });
        }
      }
    }

    if (photoFailed && changedProfileFields(before, after).isEmpty) {
      _stayOpen(messenger, "The photo didn't upload. Try again.");
      return;
    }

    try {
      await users
          .updateProfile(uid, before: before, after: after)
          .timeout(_writeTimeout);
    } on TimeoutException {
      // Not a definite failure: Firestore keeps the write queued. So these
      // changes count as saved here, and undoing them is a new change.
      _saved = after;
      _stayOpen(
        messenger,
        "No response yet — your changes may still go through once you're "
        'online.${photoFailed ? " The photo didn't upload." : ''}',
        isError: false,
      );
      return;
    } catch (e) {
      developer.log('Saving the profile failed: $e', name: 'GiftQuest');
      _stayOpen(messenger, "Couldn't save your profile. Try again.");
      return;
    }
    _showMessage(
      messenger,
      photoFailed ? "Saved, but the photo didn't upload." : 'Profile updated.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop();
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard changes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              'Discard',
              style: TextStyle(color: Theme.of(dialogContext).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final image = _photoImage;
    final notice = _notice;

    return PopScope(
      canPop: !_saving && !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit profile'),
          automaticallyImplyLeading: !_saving,
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: StickerAvatar(
                    image: image,
                    onTap: _saving ? () {} : _pickPhoto,
                  ),
                ),
                if (image != null) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: _saving ? null : _removePhoto,
                      child: const Text('Remove photo'),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                TextField(
                  controller: _nameController,
                  enabled: !_saving,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(_maxNameLength),
                  ],
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: _onTyped,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nicknameController,
                  enabled: !_saving,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(_maxNameLength),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Nickname',
                    helperText: 'This is what your partner sees.',
                  ),
                  onChanged: _onTyped,
                ),
                const SizedBox(height: 20),
                Text(
                  'Email',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(widget.profile.email, style: theme.textTheme.bodyLarge),
                if (notice != null) ...[
                  const SizedBox(height: 16),
                  StickerCard(
                    key: _noticeKey,
                    color: notice.isError ? scheme.errorContainer : null,
                    borderColor: notice.isError ? scheme.error : null,
                    child: Text(
                      notice.text,
                      style: TextStyle(
                        color: notice.isError
                            ? scheme.onErrorContainer
                            : scheme.onSurface,
                      ),
                    ),
                  ),
                ],
                SizedBox(height: notice != null ? 20 : 28),
                StickerButton(
                  label: 'Save',
                  onPressed: _canSave ? _save : null,
                  isLoading: _saving,
                ),
                if (_uploading) ...[
                  const SizedBox(height: 12),
                  Text(
                    _uploadIsSlow
                        ? 'Still uploading. Your connection looks slow.'
                        : 'Uploading photo…',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

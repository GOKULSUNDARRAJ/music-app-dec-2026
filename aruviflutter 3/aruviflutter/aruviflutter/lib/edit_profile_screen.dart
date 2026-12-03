import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'color_utils.dart';
import 'services/user_profile_service.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final UserProfileService _profileService = UserProfileService();
  final ImagePicker _picker = ImagePicker();
  late final TextEditingController _nameController;

  String _initialName = '';
  String _phoneNumber = '';
  String _currentImageUrl = '';
  File? _pickedImageFile;
  bool _removeExistingImage = false;
  bool _isLoadingProfile = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _nameController.addListener(_onFieldChanged);
    _initializeProfile();
  }

  void _onFieldChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _initializeProfile() async {
    await _profileService.loadFromPrefs();
    if (!mounted) return;

    final loadedName = _profileService.userName == 'User'
        ? ''
        : _profileService.userName;
    setState(() {
      _initialName = loadedName;
      _nameController.text = loadedName;
      _phoneNumber = _profileService.userMobile;
      _currentImageUrl = _profileService.userImage;
      _isLoadingProfile = true;
    });

    await _profileService.syncFromBackend();
    if (!mounted) return;

    final syncedName = _profileService.userName == 'User'
        ? ''
        : _profileService.userName;
    setState(() {
      if (_nameController.text.trim() == _initialName.trim() ||
          _nameController.text.trim().isEmpty) {
        _nameController.text = syncedName;
      }
      _initialName = syncedName;
      _phoneNumber = _profileService.userMobile;
      if (_pickedImageFile == null && !_removeExistingImage) {
        _currentImageUrl = _profileService.userImage;
      }
      _isLoadingProfile = false;
    });
  }

  bool get _hasChanges {
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed != _initialName.trim()) return true;
    if (_pickedImageFile != null) return true;
    if (_removeExistingImage && _currentImageUrl.isNotEmpty) return true;
    return false;
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 900,
        maxHeight: 900,
        imageQuality: 85,
      );
      if (file != null && mounted) {
        setState(() {
          _pickedImageFile = File(file.path);
          _removeExistingImage = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Unable to access photo. Please check permissions.'),
          ),
        );
    }
  }

  void _showPhotoOptionsSheet() {
    FocusScope.of(context).unfocus();
    final hasAnyPhoto = _pickedImageFile != null ||
        (!_removeExistingImage && _currentImageUrl.isNotEmpty);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Change profile photo',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined, color: Colors.white),
                  title: const Text(
                    'Choose from library',
                    style: TextStyle(color: Colors.white, fontSize: 15),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _pickPhoto(ImageSource.gallery);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.camera_alt_outlined, color: Colors.white),
                  title: const Text(
                    'Take photo',
                    style: TextStyle(color: Colors.white, fontSize: 15),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _pickPhoto(ImageSource.camera);
                  },
                ),
                if (hasAnyPhoto)
                  ListTile(
                    leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                    title: const Text(
                      'Remove current photo',
                      style: TextStyle(color: Colors.redAccent, fontSize: 15),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      setState(() {
                        _pickedImageFile = null;
                        _removeExistingImage = true;
                      });
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _saveProfile() async {
    if (!_hasChanges || _isSaving) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _isSaving = true;
    });

    final result = await _profileService.updateProfile(
      newName: _nameController.text.trim(),
      imageFile: _pickedImageFile,
      removeImage: _removeExistingImage,
    );

    if (!mounted) return;
    setState(() {
      _isSaving = false;
    });

    if (result.ok) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(result.message),
            backgroundColor: Colors.redAccent,
          ),
        );
    }
  }

  Widget _buildAvatarContent(String displayInitial) {
    if (_pickedImageFile != null) {
      return ClipOval(
        child: Image.file(
          _pickedImageFile!,
          width: 140,
          height: 140,
          fit: BoxFit.cover,
        ),
      );
    }

    if (!_removeExistingImage && _currentImageUrl.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: _currentImageUrl,
          width: 140,
          height: 140,
          fit: BoxFit.cover,
          errorWidget: (_, __, ___) => Center(
            child: Text(
              displayInitial,
              style: const TextStyle(
                color: Colors.black,
                fontSize: 64,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      );
    }

    return Center(
      child: Text(
        displayInitial,
        style: const TextStyle(
          color: Colors.black,
          fontSize: 64,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _nameController.removeListener(_onFieldChanged);
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trimmedName = _nameController.text.trim();
    final displayInitial = trimmedName.isNotEmpty
        ? trimmedName[0].toUpperCase()
        : (_initialName.isNotEmpty ? _initialName[0].toUpperCase() : 'U');
    final canSave = _hasChanges && !_isSaving;

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: const Color(0xFF121212),
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.close, color: Colors.white, size: 28),
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Edit profile',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: TextButton(
              onPressed: canSave ? _saveProfile : null,
              child: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : Text(
                      'Save',
                      style: TextStyle(
                        color: canSave ? Colors.white : Colors.white54,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 28),
              Center(
                child: GestureDetector(
                  onTap: _isSaving ? null : _showPhotoOptionsSheet,
                  child: SizedBox(
                    width: 140,
                    height: 140,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 140,
                          height: 140,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: getAvatarColor(trimmedName),
                          ),
                          child: _buildAvatarContent(displayInitial),
                        ),
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(6),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black38,
                                  blurRadius: 6,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.edit_outlined,
                              color: Colors.black87,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 44),

              // Editable Name Row
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 100,
                      child: Text(
                        'Name',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _nameController,
                        enabled: !_isSaving,
                        cursorColor: Colors.white,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                        ),
                        decoration: const InputDecoration(
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 4),
                          border: InputBorder.none,
                          hintText: 'Your name',
                          hintStyle: TextStyle(color: Colors.white38),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF2A2A2A), height: 1, thickness: 1),

              // Read-only Phone Row (cannot be edited)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(
                      const SnackBar(
                        content: Text('Phone number cannot be edited'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 100,
                        child: Text(
                          'Phone',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          _phoneNumber.isNotEmpty
                              ? _phoneNumber
                              : (_isLoadingProfile ? 'Loading...' : 'Not linked'),
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.lock_outline,
                        color: Colors.white38,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(color: Color(0xFF2A2A2A), height: 1, thickness: 1),
            ],
          ),
        ),
      ),
    );
  }
}

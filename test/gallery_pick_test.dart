import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:notty/services/platform_services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('photos are picked in the gallery, not in the Files app', () {
    final was = ImagePickerPlatform.instance;
    addTearDown(() => ImagePickerPlatform.instance = was);
    final android = ImagePickerAndroid();
    ImagePickerPlatform.instance = android;
    RealPlatformServices();
    expect(android.useAndroidPhotoPicker, isTrue);
  });
}

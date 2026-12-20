import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dio/dio.dart';

class AppConfig {
  static const String appName = 'Vela';

  static String? _override;
  static const _storage=FlutterSecureStorage(aOptions:AndroidOptions(encryptedSharedPreferences:true));
  static Future<void> initialize() async{_override=await _storage.read(key:'vela_host');}
  static String transferUrl(String url)=>url.startsWith('/objects/')?'$apiBaseUrl$url':url;
  static Future<void> setServer(String address)async{
    final uri=Uri.tryParse(address.trim());
    if(uri==null || uri.host.isEmpty || uri.userInfo.isNotEmpty||uri.hasQuery||uri.hasFragment||!['','/','/api/v1','/api/v1/'].contains(uri.path)||!(uri.scheme=='https'||(kDebugMode&&uri.scheme=='http'))) throw const FormatException('Enter an HTTPS address or a local development address.');
    final api='${uri.origin}/api/v1';
    final response=await Dio(BaseOptions(connectTimeout:const Duration(seconds:5),receiveTimeout:const Duration(seconds:5))).get('$api/health');
    if(response.data is! Map||response.data['service']!='vela-backend')throw const FormatException('Vela server not found');
    await _storage.write(key:'vela_host',value:api);_override=api;
  }
  static String get apiBaseUrl {
    if(_override!=null)return _override!;
    const envUrl = String.fromEnvironment('VELA_API_URL');
    if (envUrl.isNotEmpty) return envUrl;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:3000/api/v1';
    }
    return 'http://localhost:3000/api/v1';
  }
}

import 'dart:convert';
import 'dart:math';
import 'package:material_ui/material_ui.dart';

/// A fresh one-time account recovery code: 32 random bytes, base64url (43 chars).
String newAccountCode() {
  final random=Random.secure();
  return base64Url.encode(List.generate(32,(_)=>random.nextInt(256))).replaceAll('=','');
}

/// Normalises a pasted recovery code (drops spaces and line breaks).
String cleanAccountCode(String input) => input.replaceAll(RegExp(r'\s'), '');

final accountCodePattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

/// Asks the user to store a new code before it is registered. Returns null on cancel.
Future<String?> showNewAccountCode(BuildContext context) async {
  final code=newAccountCode();
  return showDialog<String>(context:context,barrierDismissible:false,builder:(ctx)=>AlertDialog(
    title:const Text('Save your account recovery code'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('Store this one-time code somewhere private. Use it with your username if you forget your password. Your vault has a separate recovery key.'),
      const SizedBox(height:16),SelectableText(code,style:const TextStyle(fontFamily:'monospace',fontSize:18)),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,code),child:const Text('I saved the code'))],
  ));
}

/// Shows a code that is already active on the server (no cancel option).
Future<void> showActiveAccountCode(BuildContext context, String code, {String? intro}) {
  return showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>PopScope(
    canPop:false,
    child:AlertDialog(
      title:const Text('Your new recovery code'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(intro ?? 'Your previous recovery code no longer works. Store this new one-time code somewhere private.'),
        const SizedBox(height:16),SelectableText(code,style:const TextStyle(fontFamily:'monospace',fontSize:18)),
      ])),
      actions:[FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('I saved the code'))],
    ),
  ));
}

import 'package:flutter/material.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Privacy Policy', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: const SingleChildScrollView(
        padding: EdgeInsets.all(16.0),
        child: Text(
          '''
Privacy Policy

1. Data Collection
We collect data to provide better services to all our users.

2. Information we collect
Information you give us. For example, many of our services require you to sign up for an account.

3. How we use information we collect
We use the information we collect from all of our services to provide, maintain, protect and improve them, to develop new ones, and to protect our users.

4. Information we share
We do not share personal information with companies, organizations and individuals outside of our company unless one of the following circumstances applies.

5. Information security
We work hard to protect our users from unauthorized access to or unauthorized alteration, disclosure or destruction of information we hold.

(This is a placeholder for the actual privacy policy content)
          ''',
          style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.5),
        ),
      ),
    );
  }
}

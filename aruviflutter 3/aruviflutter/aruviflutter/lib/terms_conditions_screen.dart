import 'package:flutter/material.dart';

class TermsConditionsScreen extends StatelessWidget {
  const TermsConditionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Terms and Conditions', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: const SingleChildScrollView(
        padding: EdgeInsets.all(16.0),
        child: Text(
          '''
Terms and Conditions

1. Introduction
Welcome to our application. By accessing or using our service, you agree to be bound by these terms.

2. User Accounts
When you create an account with us, you must provide accurate, complete, and current information at all times.

3. Intellectual Property
The Service and its original content, features, and functionality are and will remain the exclusive property of the company and its licensors.

4. Links To Other Web Sites
Our Service may contain links to third-party web sites or services that are not owned or controlled by us.

5. Termination
We may terminate or suspend your account immediately, without prior notice or liability, for any reason whatsoever.

(This is a placeholder for the actual Terms and Conditions content)
          ''',
          style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.5),
        ),
      ),
    );
  }
}

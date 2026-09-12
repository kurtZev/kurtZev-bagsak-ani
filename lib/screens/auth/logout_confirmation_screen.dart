import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import '../../services/auth_provider.dart';

class LogoutConfirmationScreen extends StatelessWidget {
  const LogoutConfirmationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const lightGreen = Color(0xFFE8F2EC);
    const softText = Color(0xFF6B756E);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: Colors.white,

                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),

                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          Navigator.pop(context);
                        },

                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                          size: 19,
                        ),
                      ),

                      const Text(
                        'Log Out',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // CONFIRMATION CARD
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),

                      child: Container(
                        width: double.infinity,

                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),

                        decoration: BoxDecoration(
                          color: Colors.white,

                          borderRadius: BorderRadius.circular(16),

                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x18000000),
                              blurRadius: 15,
                              offset: Offset(0, 5),
                            ),
                          ],
                        ),

                        child: Column(
                          mainAxisSize: MainAxisSize.min,

                          children: [
                            // ICON
                            Container(
                              width: 54,
                              height: 54,

                              decoration: const BoxDecoration(
                                color: lightGreen,
                                shape: BoxShape.circle,
                              ),

                              child: const Icon(
                                Icons.logout,
                                color: darkGreen,
                                size: 28,
                              ),
                            ),

                            const SizedBox(height: 14),

                            // TITLE
                            const Text(
                              'Log Out?',
                              style: TextStyle(
                                color: Color(0xFF26352B),
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),

                            const SizedBox(height: 8),

                            // MESSAGE
                            const Text(
                              'Are you sure you want to log out of your BagsakAni account?',
                              textAlign: TextAlign.center,

                              style: TextStyle(
                                color: softText,
                                fontSize: 11,
                                height: 1.4,
                              ),
                            ),

                            const SizedBox(height: 18),

                            // BUTTONS
                            Row(
                              children: [
                                // CANCEL
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () {
                                      Navigator.pop(context);
                                    },

                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: darkGreen,

                                      side: const BorderSide(color: darkGreen),

                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),

                                    child: const Text(
                                      'Cancel',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),

                                const SizedBox(width: 8),

                                // LOG OUT
                                Expanded(
                                  child: ElevatedButton(
                                    onPressed: () async {
                                      await context.read<AuthProvider>().logout();
                                      if (context.mounted) {
                                        Navigator.pushAndRemoveUntil(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => const LoginScreen(),
                                          ),
                                          (route) => false,
                                        );
                                      }
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: darkGreen,

                                      foregroundColor: Colors.white,

                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),

                                    child: const Text(
                                      'Log Out',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

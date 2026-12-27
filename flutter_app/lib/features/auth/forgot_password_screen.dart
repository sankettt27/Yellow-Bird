import 'package:material_ui/material_ui.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/widgets/yb_widgets.dart';
import 'auth_controller.dart';

/// Password reset flow triggered from `Forgot Password?` on [LoginScreen].
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, required this.authController});

  final AuthController authController;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final TextEditingController _emailController = TextEditingController();
  bool _isSuccess = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Please enter your email or username');
      return;
    }
    setState(() => _error = null);
    final err = await widget.authController.sendPasswordReset(email);
    if (!mounted) return;
    if (err != null) {
      setState(() => _error = err);
    } else {
      setState(() => _isSuccess = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.authController,
      builder: (context, _) {
        final isBusy = widget.authController.isBusy;
        return Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded, size: 18, color: YbColors.inkMuted),
                        label: const Text(
                          'Back to Sign In',
                          style: TextStyle(color: YbColors.inkMuted, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_isSuccess)
                        _buildSuccessState(context)
                      else
                        _buildFormState(context, isBusy),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSuccessState(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: YbColors.successBg,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.check_circle_outline_rounded, size: 32, color: YbColors.successText),
        ),
        const SizedBox(height: 24),
        Text('Check Your Email', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(
          "If an account exists with that email address, we've sent a password reset link. Please check your inbox and spam folder.",
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: YbColors.inkMuted),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: YbColors.brand50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: YbColors.brand200),
          ),
          child: const Text(
            'Tip: The reset link expires in 15 minutes. If you do not receive an email, try again or contact your school administrator.',
            style: TextStyle(fontSize: 13, color: YbColors.brand800),
          ),
        ),
        const SizedBox(height: 24),
        YbPrimaryButton(
          label: 'Return to Sign In',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _buildFormState(BuildContext context, bool isBusy) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: YbColors.brand100,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.mail_outline_rounded, size: 32, color: YbColors.brand700),
        ),
        const SizedBox(height: 24),
        Text('Reset Password', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(
          "Enter the email address associated with your account and we'll send you a link to reset your password.",
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: YbColors.inkMuted),
        ),
        const SizedBox(height: 24),
        if (_error != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: YbColors.errorBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: YbColors.errorBorder),
            ),
            child: Text(_error!, style: const TextStyle(color: YbColors.errorText, fontSize: 13)),
          ),
          const SizedBox(height: 16),
        ],
        const Text(
          'Email Address',
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: YbColors.inkSecondary),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(hintText: 'you@school.edu'),
        ),
        const SizedBox(height: 20),
        YbPrimaryButton(
          label: 'Send Reset Link',
          trailingIcon: Icons.mail_outline_rounded,
          isLoading: isBusy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

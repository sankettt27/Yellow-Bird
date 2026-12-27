import 'package:material_ui/material_ui.dart';
import '../../core/theme/yb_colors.dart';
import 'auth_controller.dart';
import 'forgot_password_screen.dart';

/// Protected YellowBird Mobile Login Page.
/// Visual layout, colors, spacing, typography, icons, validation messages, and UX
/// strictly preserve `frontend/src/pages/auth/LoginPage.tsx` (`appMode === 'mobile'`).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.authController});

  final AuthController authController;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _showPassword = false;
  String? _emailError;
  String? _passwordError;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    widget.authController.clearError();
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    setState(() {
      _emailError = email.isEmpty ? 'Please enter your email' : null;
      _passwordError = password.length < 6 ? 'Password must be at least 6 characters' : null;
    });

    if (_emailError != null || _passwordError != null) return;
    await widget.authController.signIn(email: email, password: password);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.authController,
      builder: (context, _) {
        final authError = widget.authController.errorMessage;
        final isBusy = widget.authController.isBusy;

        return Scaffold(
          backgroundColor: Colors.white,
          resizeToAvoidBottomInset: true,
          body: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const SizedBox(height: 4),
                      SafeArea(
                        bottom: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(28, 10, 28, 14),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 360),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildBrandHeader(),
                                  const SizedBox(height: 22),
                                  if (authError != null) ...[
                                    _buildErrorBanner(authError),
                                    const SizedBox(height: 16),
                                  ],
                                  _PillInputField(
                                    controller: _emailController,
                                    hintText: 'Email Address',
                                    leadingIcon: Icons.person_outline_rounded,
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    autofillHints: const [AutofillHints.email],
                                  ),
                                  if (_emailError != null) _FieldErrorText(_emailError!),
                                  const SizedBox(height: 16),
                                  _PillInputField(
                                    controller: _passwordController,
                                    hintText: 'Password',
                                    leadingIcon: Icons.lock_outline_rounded,
                                    obscureText: !_showPassword,
                                    textInputAction: TextInputAction.done,
                                    autofillHints: const [AutofillHints.password],
                                    onSubmitted: (_) => _submit(),
                                    trailing: IconButton(
                                      tooltip: _showPassword ? 'Hide password' : 'Show password',
                                      onPressed: () => setState(() => _showPassword = !_showPassword),
                                      icon: Icon(
                                        _showPassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 19,
                                        color: const Color(0xFF353942),
                                      ),
                                    ),
                                  ),
                                  if (_passwordError != null) _FieldErrorText(_passwordError!),
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: isBusy
                                          ? null
                                          : () {
                                              Navigator.of(context).push(
                                                MaterialPageRoute<void>(
                                                  builder: (_) => ForgotPasswordScreen(
                                                    authController: widget.authController,
                                                  ),
                                                ),
                                              );
                                            },
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                        minimumSize: const Size(0, 32),
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        'Forgot Password?',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w500,
                                          color: YbColors.terracotta,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  _LoginCtaButton(
                                    isLoading: isBusy,
                                    onPressed: _submit,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Text(
                            'Powered by YellowBird',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF6B7280),
                            ),
                          ),
                          SizedBox(height: 10),
                          IgnorePointer(
                            child: SizedBox(
                              width: double.infinity,
                              height: 92,
                              child: CustomPaint(painter: _BottomWavePainter()),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildBrandHeader() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 126,
          height: 126,
          child: Image.asset(
            'assets/images/college-logo.png',
            fit: BoxFit.contain,
            semanticLabel: 'Sapkal Knowledge Hub',
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: YbColors.errorBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFEF4444)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.4,
                color: Color(0xFFDC2626),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PillInputField extends StatelessWidget {
  const _PillInputField({
    required this.controller,
    required this.hintText,
    required this.leadingIcon,
    this.keyboardType,
    this.textInputAction,
    this.obscureText = false,
    this.autofillHints,
    this.trailing,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hintText;
  final IconData leadingIcon;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final Iterable<String>? autofillHints;
  final Widget? trailing;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 54,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: YbColors.borderPill),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 32,
            decoration: const BoxDecoration(
              color: YbColors.splashGold,
              borderRadius: BorderRadius.horizontal(right: Radius.circular(999)),
            ),
          ),
          const SizedBox(width: 14),
          Icon(leadingIcon, size: 19, color: const Color(0xFF353942)),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              obscureText: obscureText,
              autofillHints: autofillHints,
              onSubmitted: onSubmitted,
              style: const TextStyle(
                fontSize: 15,
                color: YbColors.inkCharcoal,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: const TextStyle(color: Color(0xFF4F545E), fontSize: 15),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          if (trailing != null) ...[
            trailing!,
            const SizedBox(width: 4),
          ] else
            const SizedBox(width: 16),
        ],
      ),
    );
  }
}

class _FieldErrorText extends StatelessWidget {
  const _FieldErrorText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 20),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded, size: 12, color: Color(0xFFEF4444)),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(fontSize: 12, color: Color(0xFFEF4444)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginCtaButton extends StatelessWidget {
  const _LoginCtaButton({required this.isLoading, required this.onPressed});

  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 54,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x47B84A24),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        color: isLoading ? YbColors.terracotta.withValues(alpha: 0.65) : YbColors.terracotta,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: isLoading ? null : onPressed,
          borderRadius: BorderRadius.circular(999),
          child: Center(
            child: isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Login',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(width: 8),
                      Icon(Icons.arrow_forward_rounded, size: 19, color: Colors.white),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _BottomWavePainter extends CustomPainter {
  const _BottomWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final creamPath = Path()
      ..moveTo(0, h * (45 / 210))
      ..cubicTo(
        w * (310 / 1440), h * (135 / 210),
        w * (580 / 1440), h * (155 / 210),
        w * (880 / 1440), h * (95 / 210),
      )
      ..cubicTo(
        w * (1120 / 1440), h * (48 / 210),
        w * (1310 / 1440), h * (20 / 210),
        w, h * (58 / 210),
      )
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();

    canvas.drawPath(creamPath, Paint()..color = YbColors.splashWaveCream);

    final goldPath = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * (185 / 210))
      ..cubicTo(
        w * (340 / 1440), h * (215 / 210),
        w * (620 / 1440), h * (170 / 210),
        w * (900 / 1440), h * (115 / 210),
      )
      ..cubicTo(
        w * (1140 / 1440), h * (68 / 210),
        w * (1320 / 1440), h * (58 / 210),
        w, h * (88 / 210),
      )
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(goldPath, Paint()..color = YbColors.splashWaveGold);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

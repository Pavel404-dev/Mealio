import 'package:flutter/material.dart';

import 'tarelino_header.dart';

/// Keep the entire destination readable, including any +tag. The presentation
/// may wrap at @, but screen readers and the caller always get one address.
class AuthEmailSummary extends StatelessWidget {
  const AuthEmailSummary({
    required this.email,
    required this.addressKey,
    this.editButton,
    super.key,
  });

  final String email;
  final Key addressKey;
  final IconButton? editButton;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xfff0f7f3),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xffe2efe7)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(13, 10, editButton == null ? 14 : 6, 10),
        child: Row(
          children: [
            if (scaler.scale(15) < 23) ...[
              const DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xffd5efdf),
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 38,
                  child: Icon(
                    Icons.mail_outline_rounded,
                    color: spruce,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(width: 11),
            ],
            Expanded(
              child: Semantics(
                key: addressKey,
                label: email,
                textDirection: TextDirection.ltr,
                excludeSemantics: true,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final style = DefaultTextStyle.of(context).style.copyWith(
                      fontFamily: 'Onest',
                      fontFamilyFallback: ['OnestCyr', 'OnestExt'],
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      letterSpacing: -.2,
                      height: 1.32,
                      color: ink,
                    );
                    final at = email.lastIndexOf('@');
                    final width = TextPainter.computeWidth(
                      text: TextSpan(text: email, style: style),
                      textDirection: TextDirection.ltr,
                      textScaler: scaler,
                    );
                    if (at < 1 || width <= constraints.maxWidth) {
                      return Text(
                        email,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.left,
                        style: style,
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          email.substring(0, at),
                          style: style,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.left,
                        ),
                        Text(
                          email.substring(at),
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.left,
                          style: style.copyWith(
                            color: const Color(0xff3f695c),
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            if (editButton != null) ...[const SizedBox(width: 4), editButton!],
          ],
        ),
      ),
    );
  }
}

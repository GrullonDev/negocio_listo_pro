import 'package:material_ui/material_ui.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:negocio_listo_pro/core/branding/brand_config.dart';
import 'package:negocio_listo_pro/core/di/injection_container.dart';
import 'package:negocio_listo_pro/core/session/session_context.dart';
import 'package:negocio_listo_pro/core/theme/app_theme.dart';
import 'package:negocio_listo_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:negocio_listo_pro/features/auth/presentation/bloc/auth_event.dart';
import 'package:negocio_listo_pro/features/auth/presentation/bloc/auth_state.dart';
import 'package:negocio_listo_pro/features/auth/presentation/pages/home_page.dart';
import 'package:negocio_listo_pro/core/theme/responsive.dart';
import 'package:negocio_listo_pro/features/auth/presentation/pages/login_page.dart';
import 'package:negocio_listo_pro/core/sync/presentation/sync_bloc.dart';

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => sl<AuthBloc>()..add(const AuthSessionRequested()),
      child: MaterialApp(
        title: BrandConfig.current.businessName,
        theme: AppTheme.forBrand(BrandConfig.current),
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              textScaler: mq.textScaler.clamp(
                minScaleFactor: TextScaleLimits.min,
                maxScaleFactor: TextScaleLimits.max,
              ),
            ),
            child: child!,
          );
        },
        home: BlocListener<AuthBloc, AuthState>(
          listener: (context, state) {
            if (state is AuthAuthenticated) {
              sl<SessionContext>().setUser(state.user);
            } else if (state is AuthUnauthenticated) {
              sl<SessionContext>().clear();
            }
          },
          child: BlocBuilder<AuthBloc, AuthState>(
            builder: (context, state) {
              if (state is AuthAuthenticated) {
                return BlocProvider(
                  create: (_) {
                    final bloc = sl<SyncBloc>();
                    if (sl<SessionContext>().isRemoteSession) {
                      bloc.add(SyncStarted());
                    }
                    return bloc;
                  },
                  child: HomePage(user: state.user),
                );
              }
              return const LoginPage();
            },
          ),
        ),
      ),
    );
  }
}

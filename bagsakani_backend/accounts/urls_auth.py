from django.urls import path
from .views import (
    RegisterView,
    EmailAvailabilityView,
    RegistrationSendCodeView,
    RegistrationVerifyCodeView,
    LoginView,
    FirebaseLoginView,
    FirebaseRegisterView,
    FirebasePhoneVerifyView,
    SupabaseLoginView,
    RateLimitedTokenRefreshView,
    ChangePasswordView,
    VerifyEmailView,
    ResendVerificationView,
    ForgotPasswordView,
    ResetPasswordView,
    PasswordResetRequestView,
    PasswordResetVerifyView,
    PasswordResetConfirmView,
)

urlpatterns = [
    # Registration & Verification
    path('check-email/', EmailAvailabilityView.as_view(), name='auth_check_email'),
    path('register/send-code/', RegistrationSendCodeView.as_view(), name='auth_register_send_code'),
    path('register/verify-code/', RegistrationVerifyCodeView.as_view(), name='auth_register_verify_code'),
    path('register/', RegisterView.as_view(), name='auth_register'),
    path('verify-email/', VerifyEmailView.as_view(), name='auth_verify_email'),
    path('resend-verification/', ResendVerificationView.as_view(), name='auth_resend_verification'),

    # JWT Authentication
    path('login/', LoginView.as_view(), name='auth_login'),
    path('token/refresh/', RateLimitedTokenRefreshView.as_view(), name='token_refresh'),
    path('firebase/', FirebaseLoginView.as_view(), name='auth_firebase'),
    path('supabase/', SupabaseLoginView.as_view(), name='auth_supabase'),
    path('firebase/register/', FirebaseRegisterView.as_view(), name='auth_firebase_register'),
    # Phone number verified with Firebase Phone Authentication (signed-in users).
    path('firebase/phone/verify/', FirebasePhoneVerifyView.as_view(), name='auth_firebase_phone_verify'),

    # Password Management
    path('password/change/', ChangePasswordView.as_view(), name='password_change'),
    path('password/forgot/', ForgotPasswordView.as_view(), name='password_forgot'),
    path('password/reset/', ResetPasswordView.as_view(), name='password_reset'),

    # Forgot password with an emailed 6-digit code
    path('password-reset/request/', PasswordResetRequestView.as_view(), name='password_reset_code_request'),
    path('password-reset/verify/', PasswordResetVerifyView.as_view(), name='password_reset_code_verify'),
    path('password-reset/confirm/', PasswordResetConfirmView.as_view(), name='password_reset_code_confirm'),
]

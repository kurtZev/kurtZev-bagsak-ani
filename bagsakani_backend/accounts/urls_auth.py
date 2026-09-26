from django.urls import path
from .views import (
    RegisterView,
    LoginView,
    FirebaseLoginView,
    FirebaseRegisterView,
    RateLimitedTokenRefreshView,
    ChangePasswordView,
    VerifyEmailView,
    ResendVerificationView,
    ForgotPasswordView,
    ResetPasswordView,
)

urlpatterns = [
    # Registration & Verification
    path('register/', RegisterView.as_view(), name='auth_register'),
    path('verify-email/', VerifyEmailView.as_view(), name='auth_verify_email'),
    path('resend-verification/', ResendVerificationView.as_view(), name='auth_resend_verification'),

    # JWT Authentication
    path('login/', LoginView.as_view(), name='auth_login'),
    path('token/refresh/', RateLimitedTokenRefreshView.as_view(), name='token_refresh'),
    path('firebase/', FirebaseLoginView.as_view(), name='auth_firebase'),
    path('firebase/register/', FirebaseRegisterView.as_view(), name='auth_firebase_register'),

    # Password Management
    path('password/change/', ChangePasswordView.as_view(), name='password_change'),
    path('password/forgot/', ForgotPasswordView.as_view(), name='password_forgot'),
    path('password/reset/', ResetPasswordView.as_view(), name='password_reset'),
]

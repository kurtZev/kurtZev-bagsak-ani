from rest_framework import generics, status, permissions
from rest_framework.response import Response
from rest_framework_simplejwt.views import TokenObtainPairView

from .models import User
from .tokens import email_verification_token_generator, password_reset_token_generator
from .emails import send_verification_email, send_password_reset_email
from .serializers import (
    UserSerializer,
    UserRegistrationSerializer,
    CustomTokenObtainPairSerializer,
    ChangePasswordSerializer,
    VerifyEmailSerializer,
    ResendVerificationSerializer,
    ForgotPasswordSerializer,
    ResetPasswordSerializer,
)


class RegisterView(generics.CreateAPIView):
    """
    POST /api/auth/register/
    Registers a new user account, creates an unverified user (defaults to BUYER),
    generates a secure verification token, and sends a verification email.
    """
    queryset = User.objects.all()
    serializer_class = UserRegistrationSerializer
    permission_classes = [permissions.AllowAny]

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = serializer.save()

        # Generate email verification token and send verification email
        token = email_verification_token_generator.make_token(user)
        send_verification_email(user, token)

        return Response(
            {
                "message": "User registered successfully. Please check your email to verify your account.",
                "user": UserSerializer(user, context=self.get_serializer_context()).data
            },
            status=status.HTTP_201_CREATED
        )


class VerifyEmailView(generics.GenericAPIView):
    """
    POST /api/auth/verify-email/
    Verifies user's email address using a valid, non-expired verification token.
    """
    serializer_class = VerifyEmailSerializer
    permission_classes = [permissions.AllowAny]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        user = serializer.validated_data['user']
        if not user.is_verified:
            user.is_verified = True
            user.save(update_fields=['is_verified', 'updated_at'])

        return Response(
            {
                "message": "Email verified successfully.",
                "user": {
                    "id": user.id,
                    "email": user.email,
                    "is_verified": user.is_verified,
                }
            },
            status=status.HTTP_200_OK
        )


class ResendVerificationView(generics.GenericAPIView):
    """
    POST /api/auth/resend-verification/
    Generates and sends a new verification token to the user's email if not already verified.
    """
    serializer_class = ResendVerificationSerializer
    permission_classes = [permissions.AllowAny]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        email = serializer.validated_data['email']

        try:
            user = User.objects.get(email__iexact=email)
            if user.is_verified:
                return Response(
                    {"message": "This account has already been verified."},
                    status=status.HTTP_400_BAD_REQUEST
                )
            if user.is_active:
                token = email_verification_token_generator.make_token(user)
                send_verification_email(user, token)
        except User.DoesNotExist:
            # Prevent email enumeration by returning a generic success response
            pass

        return Response(
            {"message": "If an unverified account with this email exists, a verification email has been sent."},
            status=status.HTTP_200_OK
        )


class ForgotPasswordView(generics.GenericAPIView):
    """
    POST /api/auth/password/forgot/
    Initiates password reset process. Sends a single-use token without revealing
    whether the given email exists in the database.
    """
    serializer_class = ForgotPasswordSerializer
    permission_classes = [permissions.AllowAny]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        email = serializer.validated_data['email']

        try:
            user = User.objects.get(email__iexact=email)
            if user.is_active:
                token = password_reset_token_generator.make_token(user)
                send_password_reset_email(user, token)
        except User.DoesNotExist:
            # Prevent email enumeration
            pass

        return Response(
            {"message": "If an account with this email exists, a password reset link has been sent."},
            status=status.HTTP_200_OK
        )


class ResetPasswordView(generics.GenericAPIView):
    """
    POST /api/auth/password/reset/
    Resets the user's password using a valid, non-expired, single-use token.
    """
    serializer_class = ResetPasswordSerializer
    permission_classes = [permissions.AllowAny]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(
            {"message": "Password has been reset successfully."},
            status=status.HTTP_200_OK
        )


class LoginView(TokenObtainPairView):
    """
    POST /api/auth/login/
    Authenticates user and returns JWT access/refresh tokens with user details.
    """
    serializer_class = CustomTokenObtainPairSerializer
    permission_classes = [permissions.AllowAny]


class UserProfileView(generics.RetrieveUpdateAPIView):
    """
    GET /api/users/me/
    PUT /api/users/me/
    PATCH /api/users/me/
    Retrieves or updates the authenticated user's profile.
    """
    serializer_class = UserSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_object(self):
        return self.request.user


class ChangePasswordView(generics.GenericAPIView):
    """
    POST /api/auth/password/change/
    Changes the authenticated user's password.
    """
    serializer_class = ChangePasswordSerializer
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response(
            {"message": "Password changed successfully."},
            status=status.HTTP_200_OK
        )

from rest_framework import generics, status, permissions
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework_simplejwt.views import TokenObtainPairView, TokenRefreshView

from config import throttling
from config.throttling import (
    AuthTokenSubmitThrottle,
    LoginAccountThrottle,
    LoginIPThrottle,
    PasswordChangeThrottle,
    PasswordResetEmailThrottle,
    PasswordResetIPThrottle,
    RegisterIPThrottle,
    TokenRefreshThrottle,
    VerificationResendEmailThrottle,
    VerificationResendIPThrottle,
)
from .models import User
from .tokens import email_verification_token_generator, password_reset_token_generator
from .emails import send_verification_email, send_password_reset_email
from .serializers import (
    UserSerializer,
    UserRegistrationSerializer,
    CustomTokenObtainPairSerializer,
    FirebaseLoginSerializer,
    FirebaseRegistrationSerializer,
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
    throttle_classes = [RegisterIPThrottle]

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
    throttle_classes = [AuthTokenSubmitThrottle]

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
    throttle_classes = [VerificationResendIPThrottle, VerificationResendEmailThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        email = serializer.validated_data['email']

        # Unknown, already-verified and inactive accounts all get the same
        # response, so this endpoint cannot be used to test which emails are
        # registered.
        user = User.objects.filter(email__iexact=email).first()
        if user is not None and user.is_active and not user.is_verified:
            token = email_verification_token_generator.make_token(user)
            send_verification_email(user, token)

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
    throttle_classes = [PasswordResetIPThrottle, PasswordResetEmailThrottle]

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
    throttle_classes = [AuthTokenSubmitThrottle]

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
    # Per address (one IP spraying many accounts) and per account (one
    # account attacked from many IPs). Both count before the password is
    # checked, so a locked-out guess never learns whether it was right.
    throttle_classes = [LoginIPThrottle, LoginAccountThrottle]

    def post(self, request, *args, **kwargs):
        response = super().post(request, *args, **kwargs)
        if response.status_code == status.HTTP_200_OK:
            # A user who got there after a few typos starts with a clean slate.
            email = throttling.normalize_email(request.data.get('email'))
            if email:
                throttling.reset('login_account', throttling.hash_identifier(email))
        return response


class FirebaseLoginView(generics.GenericAPIView):
    """
    POST /api/auth/firebase/
    Body: { "id_token": "<Firebase ID token>",
            "name": "<only for new accounts>",
            "password": "<only to link an existing account, see below>" }

    Verifies a Firebase ID token and returns the same JWT access/refresh
    tokens and user payload as /api/auth/login/, for the Django user linked to
    that Firebase UID -- or, the first time, the existing user with that email,
    which is then linked permanently. An account whose Firebase email is not
    verified yet is linked only with its Django password in the body; a
    Django access token is not accepted as proof.
    """
    serializer_class = FirebaseLoginSerializer
    permission_classes = [permissions.AllowAny]
    # Shares the password login's per-address budget: it is the same action.
    throttle_classes = [LoginIPThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return Response(serializer.validated_data, status=status.HTTP_200_OK)


class FirebaseRegisterView(generics.CreateAPIView):
    """
    POST /api/auth/firebase/register/
    Same body and validation as /api/auth/register/. Creates the Firebase
    account and the Django user linked to it. No tokens are returned: the app
    then signs in to Firebase, sends Firebase's verification email and logs
    in through /api/auth/firebase/ like any other login.
    """
    queryset = User.objects.all()
    serializer_class = FirebaseRegistrationSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [RegisterIPThrottle]

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = serializer.save()
        return Response(
            {
                "message": "Account created.",
                "user": UserSerializer(user, context=self.get_serializer_context()).data,
            },
            status=status.HTTP_201_CREATED,
        )


class RateLimitedTokenRefreshView(TokenRefreshView):
    """
    POST /api/auth/token/refresh/
    SimpleJWT's refresh view with a per-address limit. Kept generous: the app
    signs the user out when a refresh fails.
    """
    throttle_classes = [TokenRefreshThrottle]


class UserProfileView(generics.RetrieveUpdateAPIView):
    """
    GET /api/users/me/
    PUT /api/users/me/
    PATCH /api/users/me/
    Retrieves or updates the authenticated user's profile.

    Profile picture handling (PATCH):
      * multipart with a ``profile_image`` file -> stores that exact file
      * JSON ``{"profile_image": null}``        -> clears the picture
      * field omitted entirely                  -> current picture untouched

    Parsers are declared explicitly so the multipart upload path cannot be
    broken by a later change to DEFAULT_PARSER_CLASSES.
    """
    serializer_class = UserSerializer
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]
    throttle_scope = 'profile_update'

    def get_object(self):
        return self.request.user


class ChangePasswordView(generics.GenericAPIView):
    """
    POST /api/auth/password/change/
    Changes the authenticated user's password.
    """
    serializer_class = ChangePasswordSerializer
    permission_classes = [permissions.IsAuthenticated]
    throttle_classes = [PasswordChangeThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response(
            {"message": "Password changed successfully."},
            status=status.HTTP_200_OK
        )


from rest_framework.views import APIView
from .models import BuyerLocation


class BuyerLocationUpdateView(APIView):
    """
    POST /api/users/location/
    Updates or creates the authenticated buyer's real-time GPS location.
    Used internally for location-first recommendation and newsfeed ranking.

    PRIVACY: This data is NEVER exposed to sellers.
    Body: { "latitude": float, "longitude": float, "accuracy": float (optional) }
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        lat = request.data.get('latitude')
        lon = request.data.get('longitude')
        accuracy = request.data.get('accuracy')

        if lat is None or lon is None:
            return Response(
                {'detail': 'latitude and longitude are required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        try:
            lat_f = float(lat)
            lon_f = float(lon)
            if not (-90.0 <= lat_f <= 90.0):
                raise ValueError('Latitude out of range')
            if not (-180.0 <= lon_f <= 180.0):
                raise ValueError('Longitude out of range')
        except (ValueError, TypeError) as e:
            return Response(
                {'detail': f'Invalid coordinates: {e}'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        selected_mun = request.data.get('municipality') or request.data.get('selected_municipality', '')

        # Resolve 4th District containment
        from config.district4_boundaries import is_within_4th_district, normalize_municipality_name, ILOILO_4TH_DISTRICT_NAMES
        is_within, matched_mun = is_within_4th_district(lat_f, lon_f)

        final_mun = matched_mun
        if not final_mun and selected_mun:
            norm_selected = normalize_municipality_name(selected_mun)
            if norm_selected in ILOILO_4TH_DISTRICT_NAMES:
                final_mun = norm_selected

        buyer_loc, _ = BuyerLocation.objects.update_or_create(
            user=request.user,
            defaults={
                'latitude': lat_f,
                'longitude': lon_f,
                'accuracy': float(accuracy) if accuracy is not None else None,
                'municipality': final_mun or '',
                'is_within_service_area': is_within,
            },
        )
        return Response({
            'status': 'ok',
            'location_updated': True,
            'is_within_service_area': is_within,
            'municipality': final_mun,
        })

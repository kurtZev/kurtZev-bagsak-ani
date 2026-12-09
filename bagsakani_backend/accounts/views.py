from django.conf import settings
from rest_framework import generics, status, permissions
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework_simplejwt.views import TokenObtainPairView, TokenRefreshView

from config import throttling
from config.pagination import StandardResultsPagination
from config.authentication import RevocationAwareTokenRefreshSerializer
from config.throttling import (
    AuthTokenSubmitThrottle,
    EmailCheckIPThrottle,
    LoginAccountThrottle,
    LoginIPThrottle,
    PasswordChangeThrottle,
    PasswordResetCodeEmailThrottle,
    PasswordResetEmailThrottle,
    PasswordResetIPThrottle,
    RegisterIPThrottle,
    TokenRefreshThrottle,
    VerificationResendEmailThrottle,
    VerificationResendIPThrottle,
)
from . import email_codes
from .models import User
from .tokens import password_reset_token_generator
from .emails import send_password_reset_email
from .serializers import (
    RegistrationCodeRequestSerializer,
    RegistrationCodeVerifySerializer,
    UserSerializer,
    UserRegistrationSerializer,
    CustomTokenObtainPairSerializer,
    FirebaseLoginSerializer,
    FirebasePhoneVerifySerializer,
    FirebaseRegistrationSerializer,
    SupabaseLoginSerializer,
    ChangePasswordSerializer,
    VerifyEmailSerializer,
    ResendVerificationSerializer,
    ForgotPasswordSerializer,
    ResetPasswordSerializer,
    PasswordResetRequestSerializer,
    PasswordResetVerifySerializer,
    PasswordResetConfirmSerializer,
)


def _code_sent_response(message):
    return Response(
        {
            "message": message,
            "expires_in": email_codes.code_lifetime(),
            "resend_cooldown": email_codes.resend_cooldown(),
        },
        status=status.HTTP_200_OK,
    )


class EmailAvailabilityView(generics.GenericAPIView):
    """
    POST /api/auth/check-email/
    Body: { "email": "..." }

    The sign-up form's check before anything is created: 200
    {"available": true}, or 409 EMAIL_ALREADY_REGISTERED. Says nothing else
    about the account. /api/auth/firebase/register/ enforces the same rule
    itself, so skipping this check never allows a duplicate.
    """
    serializer_class = RegistrationCodeRequestSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [EmailCheckIPThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return Response({"available": True}, status=status.HTTP_200_OK)


class RegistrationSendCodeView(generics.GenericAPIView):
    """
    POST /api/auth/register/send-code/
    Body: { "email": "..." }

    Sign-up step 1. A registered email is refused with 409
    EMAIL_ALREADY_REGISTERED; otherwise a 6-digit code is emailed (and
    replaces any earlier one). Nothing is created yet.
    """
    serializer_class = RegistrationCodeRequestSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [VerificationResendIPThrottle, VerificationResendEmailThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        email_codes.send_code(serializer.validated_data['email'], email_codes.Purpose.REGISTER)
        return _code_sent_response("We sent a 6-digit verification code to your email.")


class RegistrationVerifyCodeView(generics.GenericAPIView):
    """
    POST /api/auth/register/verify-code/
    Body: { "email": "...", "code": "123456" }

    Sign-up step 2. Returns ``email_verification_token``, which
    /api/auth/register/ and /api/auth/firebase/register/ require; it is
    single-use and expires after EMAIL_REGISTRATION_PROOF_LIFETIME.
    """
    serializer_class = RegistrationCodeVerifySerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [AuthTokenSubmitThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return Response(
            {
                "message": "Email verified. You can now create your account.",
                "email_verification_token": serializer.validated_data['email_verification_token'],
                "expires_in": settings.EMAIL_REGISTRATION_PROOF_LIFETIME,
            },
            status=status.HTTP_200_OK,
        )


class RegisterView(generics.CreateAPIView):
    """
    POST /api/auth/register/
    Registers a new user account with the chosen ``role`` (BUYER or SELLER,
    required). Requires ``email_verification_token`` from
    /api/auth/register/verify-code/, so the account is created verified.
    """
    queryset = User.objects.all()
    serializer_class = UserRegistrationSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [RegisterIPThrottle]

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = serializer.save()

        return Response(
            {
                "message": "User registered successfully.",
                "user": UserSerializer(user, context=self.get_serializer_context()).data
            },
            status=status.HTTP_201_CREATED
        )


class VerifyEmailView(generics.GenericAPIView):
    """
    POST /api/auth/verify-email/
    Body: { "email": "...", "code": "123456" }  (or the older { "token": "..." })

    Verifies an existing account's email; logging in works afterwards. A
    Firebase-linked account is marked verified in Firebase too.
    """
    serializer_class = VerifyEmailSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [AuthTokenSubmitThrottle]

    def post(self, request, *args, **kwargs):
        from .firebase_auth import mark_firebase_email_verified

        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        user = serializer.validated_data['user']
        already_verified = user.is_verified
        if not already_verified:
            user.is_verified = True
            user.save(update_fields=['is_verified', 'updated_at'])
        if user.firebase_uid:
            mark_firebase_email_verified(user.firebase_uid, user.email)

        return Response(
            {
                "message": (
                    "Your email is already verified. You can log in."
                    if already_verified else "Email verified successfully."
                ),
                "already_verified": already_verified,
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
    Body: { "email": "..." }

    Emails a new 6-digit code to an existing, unverified account (for
    /api/auth/verify-email/). Unknown, already-verified and inactive accounts
    get the same answer and the same resend cooldown, so this endpoint cannot
    be used to test which emails are registered.
    """
    serializer_class = ResendVerificationSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [VerificationResendIPThrottle, VerificationResendEmailThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        email = serializer.validated_data['email']
        purpose = email_codes.Purpose.LOGIN

        user = User.objects.filter(email__iexact=email).first()
        if user is not None and user.is_active and not user.is_verified:
            email_codes.send_code(email, purpose, name=user.name)
        else:
            wait = email_codes.claim_send_slot(email, purpose)
            if wait:
                raise email_codes.ResendCooldown(wait)

        return _code_sent_response(
            "If this account needs verification, a 6-digit code has been sent to its email."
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


class PasswordResetRequestView(generics.GenericAPIView):
    """
    POST /api/auth/password-reset/request/
    Body: { "email": "..." }

    Forgot password, step 1. Emails a 6-digit code (replacing any earlier
    one) when the email has an active account. The answer is the same when
    it has none -- same message, same per-address resend cooldown -- so the
    endpoint never tells who is registered. Limited per client address, per
    email and by that cooldown (429 RESEND_COOLDOWN with ``retry_after``).
    """
    serializer_class = PasswordResetRequestSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [PasswordResetIPThrottle, PasswordResetCodeEmailThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        email = serializer.validated_data['email']
        user = serializer.validated_data['user']
        if user is not None:
            email_codes.send_code(user.email, email_codes.Purpose.PASSWORD_RESET, name=user.name)
        else:
            # Nothing to send, but the same cooldown as a real send.
            wait = email_codes.claim_send_slot(email, email_codes.Purpose.PASSWORD_RESET)
            if wait:
                raise email_codes.ResendCooldown(wait)
        return _code_sent_response("If an account exists for this email, a 6-digit code has been sent.")


class PasswordResetVerifyView(generics.GenericAPIView):
    """
    POST /api/auth/password-reset/verify/
    Body: { "email": "...", "code": "123456" }

    Forgot password, step 2. Spends the code and returns ``reset_token`` for
    step 3: single-use, valid for PASSWORD_RESET_PROOF_LIFETIME. Wrong,
    expired and over-guessed codes answer INVALID_CODE, CODE_EXPIRED and
    TOO_MANY_ATTEMPTS.
    """
    serializer_class = PasswordResetVerifySerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [AuthTokenSubmitThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return Response(
            {
                "message": "Code verified. You can now choose a new password.",
                "reset_token": serializer.validated_data['reset_token'],
                "expires_in": settings.PASSWORD_RESET_PROOF_LIFETIME,
            },
            status=status.HTTP_200_OK,
        )


class PasswordResetConfirmView(generics.GenericAPIView):
    """
    POST /api/auth/password-reset/confirm/
    Body: { "email": "...", "reset_token": "...",
            "new_password": "...", "new_password_confirm": "..." }

    Forgot password, step 3. Sets the new password on the existing account
    and signs every device out; the user then logs in normally. No session
    is returned.
    """
    serializer_class = PasswordResetConfirmSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [AuthTokenSubmitThrottle]

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response(
            {"message": "Your password has been reset successfully."},
            status=status.HTTP_200_OK,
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


class SupabaseLoginView(generics.GenericAPIView):
    """
    POST /api/auth/supabase/
    Body: { "access_token": "<Supabase session access token>",
            and only for a new account: "role": "BUYER"|"SELLER",
            "name" (or "first_name" + "last_name"), "birth_date": "YYYY-MM-DD",
            optional "phone" }

    Answers like /api/auth/login/ (access, refresh, user) plus "created" and
    "needs_profile". A first sign-in without the sign-up fields answers 400
    { "error_code": "PROFILE_REQUIRED", "missing": [...] } and creates
    nothing. See SupabaseLoginSerializer.
    """
    serializer_class = SupabaseLoginSerializer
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


class FirebasePhoneVerifyView(generics.GenericAPIView):
    """
    POST /api/auth/firebase/phone/verify/
    Body: { "id_token": "<Firebase ID token>" }

    For the signed-in user (BagsakAni session required): saves the phone
    number Firebase Phone Authentication verified, read from the ID token
    -- see FirebasePhoneVerifySerializer. Answers
    { "success": true, "phone_verified": true, "phone_number": "+639..." }.
    """
    serializer_class = FirebasePhoneVerifySerializer
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'phone_verify'

    def post(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = serializer.save()
        return Response(
            {
                'success': True,
                'phone_verified': user.phone_verified,
                'phone_number': user.phone,
                'phone_verified_at': user.phone_verified_at,
            },
            status=status.HTTP_200_OK,
        )


class RateLimitedTokenRefreshView(TokenRefreshView):
    """
    POST /api/auth/token/refresh/
    SimpleJWT's refresh view with a per-address limit. Kept generous: the app
    signs the user out when a refresh fails. Refresh tokens issued before the
    user's sessions were revoked (password reset) are refused.
    """
    serializer_class = RevocationAwareTokenRefreshSerializer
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


class AccountDeleteView(APIView):
    """
    GET  /api/users/me/delete/
        Whether the account can be deleted now:
        { "can_delete": bool, "active_orders": n, "reason": str|null,
          "error_code": str|null, "requires": "supabase"|"firebase"|"password" }
    POST /api/users/me/delete/
        Body: { "confirm": "DELETE", "access_token": "<Supabase access token
        from a sign-in in the last few minutes>" } for a Supabase account,
        { "confirm": "DELETE", "id_token": "<fresh Firebase ID token>" }
        or, for an account not linked to Firebase, { "confirm": "DELETE",
        "password": "..." }. Deletes the account (see accounts.deletion) and
        answers { "deleted": true }; the app then signs out.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'account_delete'

    def get(self, request):
        from .deletion import AccountDeletionRefused, active_order_count, check_can_delete

        user = request.user
        reason = code = None
        try:
            check_can_delete(user)
        except AccountDeletionRefused as e:
            reason, code = e.detail['detail'], e.detail['error_code']
        return Response({
            'can_delete': reason is None,
            'active_orders': active_order_count(user),
            'reason': reason,
            'error_code': code,
            'requires': 'supabase' if user.supabase_uid else 'firebase' if user.firebase_uid else 'password',
        })

    def post(self, request):
        from .deletion import CONFIRM_WORD, check_can_delete, check_reauthentication, delete_account

        user = request.user
        if str(request.data.get('confirm', '')).strip().upper() != CONFIRM_WORD:
            return Response(
                {'detail': f'Type {CONFIRM_WORD} to confirm.', 'error_code': 'CONFIRMATION_REQUIRED'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        check_can_delete(user)
        check_reauthentication(
            user,
            id_token=request.data.get('id_token'),
            password=request.data.get('password'),
            access_token=request.data.get('access_token'),
        )
        delete_account(user)
        return Response({'deleted': True}, status=status.HTTP_200_OK)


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


# ==========================================
# FOLLOWERS & FOLLOWING
# ==========================================

def _follow_target(user_id):
    """An account that can be followed or whose lists can be read. Deleted,
    deactivated and staff accounts answer 404, like a missing one."""
    from django.shortcuts import get_object_or_404
    from .follows import public_accounts

    return get_object_or_404(public_accounts(), pk=user_id)


class FollowView(APIView):
    """
    POST   /api/users/{id}/follow/   follow this account
    DELETE /api/users/{id}/follow/   unfollow it

    Both answer with the account's authoritative figures:
        {"user_id": 40, "is_following": true,
         "followers_count": 125, "following_count": 48}

    Following is idempotent (a second POST changes nothing and notifies
    nobody); unfollowing an account not followed is not an error. Nobody can
    follow themselves. Following a seller's account is following their shop —
    /api/sellers/{id}/follow/ writes the same rows.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'follow'

    def post(self, request, user_id):
        from .follows import FollowError, follow, follow_state

        target = _follow_target(user_id)
        try:
            follow(request.user, target)
        except FollowError as e:
            return Response(
                {'detail': e.message, 'error_code': e.code},
                status=status.HTTP_400_BAD_REQUEST,
            )
        return Response(follow_state(request.user, target), status=status.HTTP_200_OK)

    def delete(self, request, user_id):
        from django.shortcuts import get_object_or_404
        from .follows import follow_state, unfollow

        # Any existing account, so a follow of an account that was since
        # deactivated can still be removed.
        target = get_object_or_404(User, pk=user_id, deleted_at__isnull=True)
        unfollow(request.user, target)
        return Response(follow_state(request.user, target), status=status.HTTP_200_OK)


class FollowStatusView(APIView):
    """
    GET /api/users/{id}/follow-status/
        {"user_id", "is_following", "followers_count", "following_count"}
    Signed-out viewers get the counts with is_following false.
    """
    permission_classes = [permissions.AllowAny]
    read_throttle_scope = 'browse'

    def get(self, request, user_id):
        from .follows import follow_state

        return Response(follow_state(request.user, _follow_target(user_id)))


class _FollowListView(generics.ListAPIView):
    """
    Paginated with the shared page envelope (20 per page,
    ``?page=``/``?page_size=``) and narrowed by ``?search=`` on the name or
    shop name. Each row says whether the viewer follows that account, from one
    EXISTS subquery for the whole page.
    """
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = StandardResultsPagination
    read_throttle_scope = 'browse'

    def accounts(self, target):
        raise NotImplementedError

    def get_serializer_class(self):
        from .serializers import FollowAccountSerializer
        return FollowAccountSerializer

    def get_queryset(self):
        from .follows import annotate_viewer_follows, search_accounts

        target = _follow_target(self.kwargs['user_id'])
        queryset = search_accounts(self.accounts(target), self.request.query_params.get('search'))
        return annotate_viewer_follows(queryset, self.request.user)


class FollowersListView(_FollowListView):
    """GET /api/users/{id}/followers/ — accounts following this one, newest first."""

    def accounts(self, target):
        from .follows import followers_of
        return followers_of(target)


class FollowingListView(_FollowListView):
    """GET /api/users/{id}/following/ — accounts this one follows, newest first."""

    def accounts(self, target):
        from .follows import followed_by
        return followed_by(target)

from django import forms
from django.contrib.auth import get_user_model

from catalog.models import Commodity
from catalog.units import UNIT_CHOICES

from ..models import Municipality, OfficeStaff, ProducerSettings, Province, Region, RegistryType
from ..services import DECISIONS


class ActionForm(forms.Form):
    action = forms.ChoiceField(choices=[(a, a) for a in (
        'START_REVIEW', 'FIELD_VISIT', 'FIELD_VISIT_DONE', 'PHONE_CONFIRMED', 'SEND_UP', 'SEND_TO_ADMIN',
        *DECISIONS,
    )])
    reason = forms.CharField(required=False, max_length=1000, widget=forms.Textarea(attrs={'rows': 2}))
    notes = forms.CharField(required=False, max_length=2000, widget=forms.Textarea(attrs={'rows': 2}))
    visit_date = forms.DateField(required=False, widget=forms.DateInput(attrs={'type': 'date'}))


class _TownChoiceMixin:
    """A town field limited to the office's area; hidden when the area is one town."""

    def _set_towns(self, towns):
        field = self.fields['municipality']
        field.queryset = towns.order_by('province', 'name')
        if towns.count() == 1:
            field.initial = towns.first()
            field.widget = forms.HiddenInput()


class RegistryUploadForm(_TownChoiceMixin, forms.Form):
    municipality = forms.ModelChoiceField(queryset=Municipality.objects.none(), label='Town')
    registry_type = forms.ChoiceField(choices=RegistryType.choices, label='Which list')
    file = forms.FileField(label='CSV file')

    def __init__(self, *args, towns, ops=False, **kwargs):
        super().__init__(*args, **kwargs)
        self._set_towns(towns)
        if ops:
            self.fields['source'] = forms.ChoiceField(
                choices=[('SUPER_ADMIN', 'Uploaded by BagsakAni admin'), ('DA_FILE', 'File from DA')],
            )

    def clean_municipality(self):
        town = self.cleaned_data['municipality']
        if town is None and self.fields['municipality'].initial is not None:
            town = self.fields['municipality'].initial
        return town


class LocalPriceForm(_TownChoiceMixin, forms.Form):
    municipality = forms.ModelChoiceField(queryset=Municipality.objects.none(), label='Town')
    commodity = forms.ModelChoiceField(queryset=Commodity.objects.filter(is_active=True), label='Product')
    market_name = forms.CharField(max_length=120, label='Market')
    observed_on = forms.DateField(label='Date', widget=forms.DateInput(attrs={'type': 'date'}))
    unit = forms.ChoiceField(choices=UNIT_CHOICES, initial='kg')
    price_low = forms.DecimalField(required=False, min_value=0, max_digits=10, decimal_places=2, label='Lowest (₱)')
    price_high = forms.DecimalField(required=False, min_value=0, max_digits=10, decimal_places=2, label='Highest (₱)')
    price_prevailing = forms.DecimalField(required=False, min_value=0, max_digits=10, decimal_places=2, label='Most common (₱)')
    note = forms.CharField(required=False, max_length=255)

    def __init__(self, *args, towns, **kwargs):
        super().__init__(*args, **kwargs)
        self._set_towns(towns)

    def clean(self):
        data = super().clean()
        from ..local_prices import check_prices
        try:
            check_prices(data.get('price_low'), data.get('price_high'), data.get('price_prevailing'))
        except ValueError as exc:
            raise forms.ValidationError(str(exc))
        return data


class LocalPriceUploadForm(_TownChoiceMixin, forms.Form):
    municipality = forms.ModelChoiceField(queryset=Municipality.objects.none(), label='Town')
    file = forms.FileField(label='CSV file')

    def __init__(self, *args, towns, **kwargs):
        super().__init__(*args, **kwargs)
        self._set_towns(towns)


class InviteStaffForm(forms.Form):
    email = forms.EmailField()
    name = forms.CharField(max_length=255)
    level = forms.ChoiceField(choices=OfficeStaff.Level.choices, label='Office')
    municipality = forms.ModelChoiceField(
        queryset=Municipality.objects.exclude(psgc_code='').order_by('province', 'name'), required=False,
        label='Town (MAO)',
    )
    province = forms.ModelChoiceField(queryset=Province.objects.all(), required=False, label='Province (PAO)')
    region = forms.ModelChoiceField(queryset=Region.objects.all(), required=False, label='Region (DA office)')
    role = forms.ChoiceField(choices=OfficeStaff.Role.choices)

    def clean_email(self):
        return self.cleaned_data['email'].strip().lower()

    def clean(self):
        data = super().clean()
        needed = {
            OfficeStaff.Level.MAO: 'municipality', OfficeStaff.Level.PAO: 'province',
            OfficeStaff.Level.DA_REGION: 'region',
        }.get(data.get('level'))
        if needed and not data.get(needed):
            self.add_error(needed, 'Choose the area for this office.')
        email = data.get('email')
        if email:
            user = get_user_model().objects.filter(email__iexact=email).first()
            if user is not None and OfficeStaff.objects.filter(user=user, is_active=True).exists():
                raise forms.ValidationError('This person is already active office staff. Remove the old office first.')
            if user is not None and (user.is_superuser or user.is_staff):
                raise forms.ValidationError('BagsakAni staff accounts cannot be office staff.')
        return data


class SettingsForm(forms.ModelForm):
    class Meta:
        model = ProducerSettings
        fields = ['sla_working_days', 'provisional_days', 'provisional_max_listings', 'provisional_max_order_value']

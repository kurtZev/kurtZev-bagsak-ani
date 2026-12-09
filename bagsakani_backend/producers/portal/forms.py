from django import forms
from django.contrib.auth import get_user_model

from ..models import MAOStaff, Municipality, ProducerSettings, RegistryType
from ..services import DECISIONS


class ActionForm(forms.Form):
    action = forms.ChoiceField(choices=[(a, a) for a in (
        'START_REVIEW', 'FIELD_VISIT', 'FIELD_VISIT_DONE', 'SEND_TO_ADMIN', *DECISIONS,
    )])
    reason = forms.CharField(required=False, max_length=1000, widget=forms.Textarea(attrs={'rows': 2}))
    notes = forms.CharField(required=False, max_length=2000, widget=forms.Textarea(attrs={'rows': 2}))
    visit_date = forms.DateField(required=False, widget=forms.DateInput(attrs={'type': 'date'}))


class RegistryUploadForm(forms.Form):
    registry_type = forms.ChoiceField(choices=RegistryType.choices, label='Which list')
    file = forms.FileField(label='CSV file')


class OpsRegistryUploadForm(RegistryUploadForm):
    municipality = forms.ModelChoiceField(queryset=Municipality.objects.all())
    source = forms.ChoiceField(choices=[('SUPER_ADMIN', 'Uploaded by BagsakAni admin'), ('DA_FILE', 'File from DA')])


class InviteStaffForm(forms.Form):
    email = forms.EmailField()
    name = forms.CharField(max_length=255)
    municipality = forms.ModelChoiceField(queryset=Municipality.objects.all())
    role = forms.ChoiceField(choices=MAOStaff.Role.choices)

    def clean_email(self):
        return self.cleaned_data['email'].strip().lower()

    def clean(self):
        data = super().clean()
        email = data.get('email')
        if email:
            user = get_user_model().objects.filter(email__iexact=email).first()
            if user is not None and MAOStaff.objects.filter(user=user, is_active=True).exists():
                raise forms.ValidationError('This person is already active MAO staff. Deactivate the old office first.')
            if user is not None and (user.is_superuser or user.is_staff):
                raise forms.ValidationError('BagsakAni staff accounts cannot be MAO staff.')
        return data


class SettingsForm(forms.ModelForm):
    class Meta:
        model = ProducerSettings
        fields = ['sla_working_days', 'provisional_days', 'provisional_max_listings', 'provisional_max_order_value']

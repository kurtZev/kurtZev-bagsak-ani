from rest_framework import serializers

from .models import SellerAgreement, SellerAgreementAcceptance


class SellerAgreementSerializer(serializers.ModelSerializer):
    sections = serializers.SerializerMethodField()

    class Meta:
        model = SellerAgreement
        fields = ['id', 'version', 'title', 'effective_date', 'published_at', 'summary_of_changes',
                  'requires_reacceptance', 'content', 'sections']

    def get_sections(self, obj):
        """The text split at '## ' headings, so the app can lay it out."""
        sections, current = [], {'heading': '', 'body': []}
        for line in obj.content.splitlines():
            if line.startswith('## '):
                if current['heading'] or any(part.strip() for part in current['body']):
                    sections.append(current)
                current = {'heading': line[3:].strip(), 'body': []}
            else:
                current['body'].append(line)
        sections.append(current)
        return [
            {'heading': s['heading'], 'body': '\n'.join(s['body']).strip()}
            for s in sections if s['heading'] or '\n'.join(s['body']).strip()
        ]


class SellerAgreementAcceptanceSerializer(serializers.ModelSerializer):
    class Meta:
        model = SellerAgreementAcceptance
        fields = ['id', 'agreement_version', 'agreement_title', 'agreement_effective_date',
                  'status', 'accepted_at', 'accepted_at_manila']


class AcceptInputSerializer(serializers.Serializer):
    version = serializers.CharField(max_length=20)
    agreed = serializers.BooleanField()

    def validate_agreed(self, value):
        if value is not True:
            raise serializers.ValidationError('Please tick "I have read and agree to the BagsakAni Seller Agreement."')
        return value

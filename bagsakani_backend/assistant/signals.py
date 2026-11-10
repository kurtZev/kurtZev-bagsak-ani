from django.conf import settings
from django.db.models.signals import post_save
from django.dispatch import receiver


@receiver(post_save, sender=settings.AUTH_USER_MODEL, dispatch_uid='assistant_purge_conversations_on_account_deletion')
def purge_conversations_of_deleted_accounts(sender, instance, **kwargs):
    """
    Account deletion anonymizes the user row instead of deleting it
    (accounts.deletion), so CASCADE never fires. Remove the AI chat history
    as soon as the account is marked deleted.
    """
    if getattr(instance, 'deleted_at', None) is None:
        return
    from .models import AIConversation

    AIConversation.objects.filter(user_id=instance.pk).delete()

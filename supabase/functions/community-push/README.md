# Community push delivery

The Community inbox stores alert history. This Edge Function sends pending
alerts through Firebase Cloud Messaging. It includes only generic text and a
notification ID. The signed-in app checks access to the item when it opens it.

## Set up a deployment

1. Apply the Community notifications migration.
2. In the Firebase project matching the Android and iOS app settings, enable
   Firebase Cloud Messaging HTTP v1. Use a dedicated Google service account
   with the **Firebase Cloud Messaging API Admin** role for the sending project.
   For iOS, configure the matching app's APNs credential in Firebase as well.
3. Set `COMMUNITY_PUSH_FIREBASE_ACCOUNT` to the service account credential JSON
   and `COMMUNITY_PUSH_SCHEDULER_SECRET` to a randomly generated secret of at
   least 32 bytes in the hosted Edge Function secret store. Keep both out of the
   app, Git, and logs. The Edge runtime supplies the Supabase service role key.
4. Deploy `community-push` with the gateway JWT check disabled
   (`supabase functions deploy community-push --no-verify-jwt`). The endpoint
   checks the private scheduling header on every invocation.
5. Store the same scheduler secret in Supabase Vault as
   `community_push_scheduler_secret`. Store the deployed worker URL as
   `community_push_url`. With `pg_cron` and `pg_net` enabled, schedule it once:

   ```sql
   select cron.schedule(
     'community-push',
     '* * * * *',
     $$
     select net.http_post(
       url := (select decrypted_secret from vault.decrypted_secrets
               where name = 'community_push_url'),
       headers := jsonb_build_object(
         'Content-Type', 'application/json',
         'x-community-push-key',
         (select decrypted_secret from vault.decrypted_secrets
          where name = 'community_push_scheduler_secret')
       ),
       body := '{}'::jsonb,
       timeout_milliseconds := 55000
     );
     $$
   );
   ```

6. Test with two verified accounts and a device that has allowed notifications.
   Send a template, request to follow a private account, and post after the
   other account has opted in for that author. Tap each alert and confirm the
   destination. Run `node --test supabase/functions/community-push/transport.test.mjs`
   to check push payloads and delivery outcomes locally.

import os

from joobq import JoobQClient, JoobQWorker, job


@job("welcome.email", queue="default")
def welcome_email(payload, ctx):
    print(f"Welcome email sent to {payload['to']}")
    return {"sent_to": payload["to"]}


client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQ_SDK_TOKEN"])
worker = JoobQWorker(client, "welcome-worker-1", ["default"])
worker.register_job(welcome_email)
worker.start()

defmodule PhoenixKitPosts.Workers.PublishScheduledPostsJob do
  @moduledoc """
  Oban worker that publishes the scheduled posts that are due.

  It calls `PhoenixKitPosts.process_scheduled_posts/0`, which moves every
  post with `status: "scheduled"` and `scheduled_at <= now` to `"public"`.

  ## Configuration

  A host does not need to schedule this worker. Core's
  `PhoenixKit.ScheduledJobs.Workers.ProcessScheduledJobsWorker`, which
  `mix phoenix_kit.install` / `mix phoenix_kit.update` put in the Oban
  crontab, runs each post's own publish job and then the same
  `process_scheduled_posts/0` sweep as a catch-up. Core's installer treats a
  crontab entry for this worker as a duplicate of that sweep. The worker is
  kept for a host that wants to run the sweep itself, for example with
  `Oban.insert/1`.

  ## Behavior

  - Processes all posts with `status: "scheduled"` and `scheduled_at <= now`
  - Sets their status to `"public"` and `published_at`
  - Logs how many posts it published
  - Retries up to 3 times on failure (`max_attempts: 3`)
  """
  use Oban.Worker, queue: :posts, max_attempts: 3

  require Logger

  @doc """
  Process scheduled posts that are ready to be published.

  Runs whenever the job is executed; see the module doc for what schedules it.
  """
  @impl Oban.Worker
  def perform(%Oban.Job{args: _args}) do
    {:ok, published_count} = PhoenixKitPosts.process_scheduled_posts()

    if published_count > 0 do
      Logger.info("PublishScheduledPostsJob: Successfully published #{published_count} post(s)")
    end

    :ok
  end
end

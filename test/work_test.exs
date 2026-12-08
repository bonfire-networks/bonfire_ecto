defmodule Bonfire.Ecto.Acts.WorkTest do
  @moduledoc "What `Work` writes when an epic runs, as the epics that use it run it: `Begin`, the acts that queue work, `Work`, `Commit`."
  use Bonfire.DataCase, async: true
  @moduletag :backend

  alias Bonfire.Common.Repo
  alias Bonfire.Data.Time.TimeSpan
  alias Bonfire.Epics.Epic
  alias Bonfire.Ecto.Acts.{Begin, Commit, Work}

  defmodule QueueAct do
    @moduledoc "A test act: assigns each `{key, entry}` of its `:entries` option and queues it in `Work`, in the order given."
    alias Bonfire.Epics.Epic
    alias Bonfire.Ecto.Acts.Work

    def run(epic, act) do
      Enum.reduce(act.options[:entries], epic, fn {key, entry}, epic ->
        epic
        |> Epic.assign(key, entry)
        # `add_after/2` keeps the order the entries are given in (`add/2` would reverse it)
        |> Work.add_after(key)
      end)
    end
  end

  defp run_epic(entries) do
    Epic.from_spec!([Begin, {QueueAct, entries: entries}, Work, Commit])
    |> Epic.assign(:options, crash: false)
    |> Epic.run()
  end

  defp insert_span!(attrs \\ %{timezone: "Europe/London"}) do
    object = Fake.fake_user!()

    {:ok, span} =
      %TimeSpan{id: object.id}
      |> TimeSpan.changeset(attrs)
      |> Repo.insert()

    span
  end

  defp insert_changeset(attrs \\ %{timezone: "Europe/London"}) do
    object = Fake.fake_user!()

    %TimeSpan{id: object.id}
    |> TimeSpan.changeset(attrs)
    |> Map.put(:action, :insert)
  end

  describe "the operations on a changeset" do
    test "an insert is written and its result is assigned under its key" do
      changeset = insert_changeset()
      id = changeset.data.id

      epic = run_epic(span: changeset)

      assert epic.errors == []
      assert %TimeSpan{id: ^id, timezone: "Europe/London"} = epic.assigns[:span]
      assert %TimeSpan{timezone: "Europe/London"} = Repo.get(TimeSpan, id)
    end

    test "an update is written and its result is assigned under its key" do
      span = insert_span!()

      changeset =
        span
        |> TimeSpan.changeset(%{timezone: "Europe/Paris"})
        |> Map.put(:action, :update)

      epic = run_epic(span: changeset)

      assert epic.errors == []
      assert %TimeSpan{timezone: "Europe/Paris"} = epic.assigns[:span]
      assert %TimeSpan{timezone: "Europe/Paris"} = Repo.get(TimeSpan, span.id)
    end

    test "a delete is written" do
      span = insert_span!()

      changeset =
        span
        |> Ecto.Changeset.change()
        |> Map.put(:action, :delete)

      epic = run_epic(span: changeset)

      assert epic.errors == []
      assert Repo.get(TimeSpan, span.id) == nil
    end
  end

  describe "a guarded update" do
    test "that matches its expected row count is written and its rows are assigned" do
      span = insert_span!()
      query = Ecto.Query.from(t in TimeSpan, where: t.id == ^span.id)

      epic = run_epic(guarded: {:guarded_update, query, [timezone: "Europe/Paris"], 1})

      assert epic.errors == []
      assert [%TimeSpan{timezone: "Europe/Paris"}] = epic.assigns[:guarded]
      assert %TimeSpan{timezone: "Europe/Paris"} = Repo.get(TimeSpan, span.id)
    end

    test "that matches no row adds an error and rolls back the insert queued before it" do
      span = insert_span!()
      inserted = insert_changeset()

      query =
        Ecto.Query.from(t in TimeSpan, where: t.id == ^span.id and t.timezone == "Nowhere/Land")

      epic =
        run_epic(
          span: inserted,
          guarded: {:guarded_update, query, [timezone: "Europe/Paris"], 1}
        )

      assert epic.errors != []
      assert Repo.get(TimeSpan, inserted.data.id) == nil
      assert %TimeSpan{timezone: "Europe/London"} = Repo.get(TimeSpan, span.id)
    end
  end

  describe "an entry Work does not understand" do
    test "adds an error instead of being dropped" do
      epic = run_epic(odd: %{not: :a_changeset})

      assert epic.errors != []
    end
  end
end

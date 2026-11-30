//! The list the page draws: what the person is looking at (the list, the filter, the groups folded)
//! made from the lists the session holds, as the topic `issues` and the answer of `view`, and the
//! names of the lists a person can go to.

use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use pencere::{Options, ViewError};
use serde::Serialize;

use crate::linear::inbox::Note;
use crate::linear::{Entry, Filters, Issue, Listing, Scope, plain};
use crate::model::filter::Filter;
use crate::model::groups::{Group, group};
use crate::model::projects;
use crate::model::time::short_date;
use crate::session::{Session, State};

#[derive(Debug, Serialize)]
pub struct LabelMessage {
    /// Linear's id of the label: what a change adds or removes it by.
    pub id: String,
    pub name: String,
    pub color: String,
}

/// Linear's ids of what an issue is of and in, which the page names in a change and by which a menu
/// marks what the issue has: the team, the state, the person, the project and the cycle, with its
/// estimate and its due date.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Ids {
    pub team_id: Option<String>,
    pub state_id: String,
    pub assignee_id: Option<String>,
    pub project_id: Option<String>,
    pub cycle_id: Option<String>,
    /// Points, where the team estimates and the issue has some.
    pub estimate: Option<u32>,
    /// `2026-11-15`.
    pub due_date: Option<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RowMessage {
    pub id: String,
    pub identifier: String,
    pub title: String,
    /// Where the issue is in Linear, and the name of the branch Linear suggests for it (none where
    /// it has none): what the page copies. Neither holds a control character.
    pub url: String,
    pub branch_name: Option<String>,
    pub priority: &'static str,
    pub updated: String,
    pub labels: Vec<LabelMessage>,
    /// Whose it is, for the list of all issues: "you", a name, or nothing.
    pub assignee: Option<String>,
    #[serde(flatten)]
    pub ids: Ids,
    /// For a row of the inbox: who caused its notification, what it is about, and whether it is unread.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub note: Option<NoteMessage>,
    /// For a row of the inbox, the state of its issue: its group is not its state.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub state: Option<RowState>,
}

#[derive(Debug, Serialize)]
pub struct RowState {
    pub name: String,
    pub kind: &'static str,
}

#[derive(Debug, Serialize)]
pub struct NoteMessage {
    pub who: Option<String>,
    pub what: &'static str,
    pub unread: bool,
}

pub fn ids(issue: &Issue) -> Ids {
    Ids {
        team_id: issue.team.as_ref().map(|team| team.id.clone()),
        state_id: issue.state.id.clone(),
        assignee_id: issue.assignee.as_ref().map(|who| who.id.clone()),
        project_id: issue.project.as_ref().map(|project| project.id.clone()),
        cycle_id: issue.cycle.as_ref().map(|cycle| cycle.id.clone()),
        estimate: issue.estimate,
        due_date: issue.due_date.clone(),
    }
}

pub fn labels(issue: &Issue) -> Vec<LabelMessage> {
    issue
        .labels
        .iter()
        .map(|label| LabelMessage {
            id: label.id.clone(),
            name: label.name.clone(),
            color: label.color.clone(),
        })
        .collect()
}

#[derive(Debug, Serialize)]
pub struct GroupMessage {
    pub key: String,
    pub name: String,
    pub kind: &'static str,
    /// How many issues the group holds (with the filter on).
    pub count: usize,
    pub closed: bool,
    /// The rows of the group; none where it is folded.
    pub rows: Vec<RowMessage>,
    /// In the list of projects, the projects of the group (in the place of `rows`); none where it is
    /// folded.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub projects: Vec<ProjectMessage>,
}

/// A project as its line in the list of projects has it.
#[derive(Debug, Serialize)]
pub struct ProjectMessage {
    pub id: String,
    pub name: String,
    pub url: String,
    pub health: Option<&'static str>,
    pub stale: bool,
    pub progress: u8,
    pub lead: Option<String>,
    pub start: Option<String>,
    pub target: Option<String>,
    pub late: bool,
    pub update: Option<ProjectUpdateMessage>,
}

#[derive(Debug, Serialize)]
pub struct ProjectUpdateMessage {
    pub who: Option<String>,
    pub at: String,
    pub summary: Option<String>,
}

/// A word of Linear's as a line tells it: no control character, cut at 300 characters.
pub(super) fn told(text: &str) -> String {
    let plain = plain(text);
    match plain.char_indices().nth(300) {
        Some((end, _)) => plain[..end].to_owned(),
        None => plain,
    }
}

/// A whole percent of a part from 0 to 1.
fn percent(part: f64) -> u8 {
    // (Within 0 and 100 after the clamp: the cast keeps it.)
    #[allow(clippy::cast_possible_truncation, clippy::cast_sign_loss)]
    let whole = (part.clamp(0.0, 1.0) * 100.0).round() as u8;
    whole
}

/// The line of `project`, as of `today` (`2026-11-24`).
fn project_line(project: &crate::linear::projects::Project, today: &str) -> ProjectMessage {
    let this_year = projects::year_of(today);
    let day = |date: &Option<String>, resolution: &Option<String>| {
        date.as_deref()
            .map(|date| told(&projects::when(date, resolution.as_deref(), this_year)))
    };
    ProjectMessage {
        id: project.id.clone(),
        name: told(&project.name),
        url: plain(&project.url),
        health: match project.health.as_deref() {
            Some("onTrack") => Some("onTrack"),
            Some("atRisk") => Some("atRisk"),
            Some("offTrack") => Some("offTrack"),
            _ => None,
        },
        stale: project
            .last_update
            .as_ref()
            .is_some_and(|update| update.is_stale),
        progress: percent(project.progress),
        lead: project.lead.as_ref().map(|lead| {
            if lead.is_me {
                "you".to_owned()
            } else {
                told(&lead.display_name)
            }
        }),
        start: day(&project.start_date, &project.start_date_resolution),
        target: day(&project.target_date, &project.target_date_resolution),
        late: projects::late(project, today),
        update: project
            .last_update
            .as_ref()
            .map(|update| ProjectUpdateMessage {
                who: update.who().map(told),
                at: short_date(&update.created_at),
                summary: update
                    .short_summary
                    .as_deref()
                    .map(told)
                    .filter(|words| !words.is_empty()),
            }),
    }
}

/// The groups of the list of projects, as of `today`; how many the filter let through.
fn project_groups(
    listing: &Listing,
    words: &str,
    closed: &HashMap<String, bool>,
    today: &str,
) -> (Vec<GroupMessage>, usize) {
    let mut matched = 0;
    let groups = projects::group(&listing.projects, words)
        .into_iter()
        .map(|found| {
            let key = found.id.to_owned();
            let folded = words.trim().is_empty()
                && closed
                    .get(&key)
                    .copied()
                    .unwrap_or_else(|| found.folded_at_first());
            matched += found.projects.len();
            GroupMessage {
                key,
                name: told(found.name),
                kind: match found.kind {
                    "started" => "started",
                    "planned" => "planned",
                    "paused" => "paused",
                    "backlog" => "backlog",
                    "completed" => "completed",
                    "canceled" => "canceled",
                    _ => "other",
                },
                count: found.projects.len(),
                closed: folded,
                rows: Vec::new(),
                projects: if folded {
                    Vec::new()
                } else {
                    found
                        .projects
                        .iter()
                        .map(|project| project_line(project, today))
                        .collect()
                },
            }
        })
        .collect();
    (groups, matched)
}

/// The person's day as the page told it, else the day of the system's clock in UTC: `2026-11-24`.
pub(super) fn today(state: &State) -> String {
    state.today.clone().unwrap_or_else(|| {
        crate::linear::inbox::moment(crate::session::now_seconds())[..10].to_owned()
    })
}

#[derive(Debug, Serialize)]
pub struct ErrorMessage {
    pub kind: &'static str,
    pub message: String,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Counts {
    /// How many issues are the person's.
    pub mine: usize,
    /// There are more than the program takes of that list.
    pub mine_cut: bool,
    /// How many the list the page looks at holds (the same as `mine` where it is My issues), and
    /// whether there are more than the program takes of it.
    pub shown: usize,
    pub shown_cut: bool,
    /// How many of those are open: what the list button says.
    pub shown_open: usize,
}

/// A cycle of a list of the card.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CycleMessage {
    pub number: u32,
    /// When it ends, as Linear says it.
    pub ends_at: String,
    /// The day it ends, as the dates of the lists are written (`Nov 15`): the same way, once.
    pub ends: String,
}

/// A list a person can go to: what to ask for it by (`kind` and `id`), what it is called, and what
/// the card says of it.
#[derive(Debug, Serialize)]
pub struct ItemMessage {
    /// `view:<id>`: the name the page keeps it by.
    pub key: String,
    pub kind: &'static str,
    pub id: Option<String>,
    pub title: String,
    /// Where in the card it stands: `favorite`, `team`, `view` or `project`.
    pub section: &'static str,
    /// The key of the team it is of (`ACM`).
    pub team: Option<String>,
    pub cycle: Option<CycleMessage>,
}

/// The lists a person can go to, besides My issues and All issues, as Linear last said them.
#[derive(Debug, Serialize)]
pub struct CatalogMessage {
    /// Linear has said them (the first time it was asked).
    pub loaded: bool,
    /// Why the last asking could not, where it could not.
    pub error: Option<ErrorMessage>,
    pub items: Vec<ItemMessage>,
}

/// The name a scope is kept by: `mine`, `all`, or `view:<id>`.
#[must_use]
pub fn scope_key(scope: &Scope) -> String {
    match scope.id() {
        Some(id) => format!("{}:{id}", scope.kind()),
        None => scope.kind().to_owned(),
    }
}

fn item(entry: &Entry) -> ItemMessage {
    ItemMessage {
        key: scope_key(&entry.scope),
        kind: entry.scope.kind(),
        id: entry.scope.id().map(str::to_owned),
        title: entry.title.clone(),
        section: entry.section.name(),
        team: entry.team.clone(),
        cycle: entry.cycle.as_ref().map(|cycle| CycleMessage {
            number: cycle.number,
            ends_at: cycle.ends_at.clone(),
            ends: short_date(&cycle.ends_at),
        }),
    }
}

/// What the lists are narrowed by in Linear, as the page set it: the status names, the priorities
/// (`urgent` to `none`), the assignees (`me`, `none`, or Linear's id of a person), the label names
/// and the projects (`none`, or Linear's id).
#[derive(Debug, Serialize)]
pub struct FiltersMessage {
    pub status: Vec<String>,
    pub priority: Vec<String>,
    pub assignee: Vec<String>,
    pub labels: Vec<String>,
    pub project: Vec<String>,
}

impl From<&Filters> for FiltersMessage {
    fn from(filters: &Filters) -> Self {
        Self {
            status: filters.status.clone(),
            priority: filters.priority.clone(),
            assignee: filters.assignee.clone(),
            labels: filters.labels.clone(),
            project: filters.project.clone(),
        }
    }
}

#[derive(Debug, Serialize)]
pub struct WorkingMessage {
    /// The name of the agent the issue was handed to.
    pub agent: &'static str,
    /// Its pane has written nothing for a while: the agent is done, or waits for the person.
    pub idle: bool,
    /// bateri's id of the pane the mark is of (`p41`): a mark that comes to another pane is another
    /// agent's, and the page does not take it for this one stopping.
    pub pane: String,
}

#[derive(Debug, Serialize)]
pub struct Snapshot {
    /// How many times what the program holds had changed when this was told: `view` answers and the
    /// topic pushes on threads of their own, and the page lets go of one told with a lower number
    /// than one it has taken.
    pub generation: u64,
    /// There are lists to show (the first answer of Linear has come).
    pub loaded: bool,
    /// Linear is being asked now, or is about to be (it was asked to, and the asking has not begun).
    pub refreshing: bool,
    pub error: Option<ErrorMessage>,
    /// Which list the page looks at: `mine`, `all`, `team`, `cycle`, `view`, `project`, `label` or
    /// `search`; and Linear's id of it, for the ones that have one (the words, for a search).
    pub scope: &'static str,
    #[serde(rename = "listId")]
    pub list_id: Option<String>,
    /// Whether that list has come: `ready`, `loading` (it is being asked for) or `failed`.
    pub listing: &'static str,
    /// What Linear narrows the list by.
    pub filters: FiltersMessage,
    /// The words the person typed in the field. Of a search they are the words of the search, and
    /// do not narrow what it found.
    pub filter: String,
    pub counts: Counts,
    /// How many issues of the scope the filter lets through.
    pub matched: usize,
    pub groups: Vec<GroupMessage>,
    /// When the lists were told, seconds since the epoch.
    pub updated: Option<u64>,
    pub organization: Option<String>,
    pub person: Option<String>,
    /// The issues an agent works on, by Linear's id.
    pub working: BTreeMap<String, WorkingMessage>,
    pub catalog: CatalogMessage,
    /// Whether the person's inbox has an unread notification of an issue: as the inbox shown says it,
    /// else as Linear last said it; null where that could not be asked.
    #[serde(rename = "inboxUnread")]
    pub inbox_unread: Option<bool>,
}

/// Whether the inbox has anything unread: its lines where it is the list shown (as Linear told it, or
/// as it was kept while Linear is asked again), else the last asking.
fn inbox_unread(state: &State) -> Option<bool> {
    if state.view.scope == Scope::Inbox
        && let Some(listing) = state.held(&Scope::Inbox, &state.view.filters)
    {
        return Some(listing.notes.values().any(|note| note.unread));
    }
    state.inbox_unread
}

/// The branch Linear suggests for an issue, as one line with no control character in it, or none.
pub fn branch_name(issue: &Issue) -> Option<String> {
    issue
        .branch_name
        .as_deref()
        .map(plain)
        .filter(|name| !name.is_empty())
}

fn row(issue: &Issue, scope: &Scope) -> RowMessage {
    row_noted(issue, scope, None)
}

/// A row, with the note of its notification where it is one of the inbox: the day it says is then the
/// notification's.
fn row_noted(issue: &Issue, scope: &Scope, note: Option<&Note>) -> RowMessage {
    RowMessage {
        id: issue.id.clone(),
        identifier: issue.identifier.clone(),
        title: issue.title.clone(),
        url: plain(&issue.url),
        branch_name: branch_name(issue),
        priority: issue.priority.name(),
        updated: short_date(note.map_or(&issue.updated_at, |note| &note.at)),
        labels: labels(issue),
        // Whose it is is said where the list is not the person's own.
        assignee: match (scope, &issue.assignee) {
            (Scope::Mine, _) | (_, None) => None,
            (_, Some(who)) if who.is_me => Some("you".to_owned()),
            (_, Some(who)) => Some(who.display_name.clone()),
        },
        ids: ids(issue),
        note: note.map(|note| NoteMessage {
            who: note.who.as_deref().map(told),
            what: note.what,
            unread: note.unread,
        }),
        state: note.map(|_| RowState {
            name: issue.state.name.clone(),
            kind: issue.state.kind.name(),
        }),
    }
}

/// The groups of the inbox: its unread issues, then the read ones (folded at first), in each the latest
/// notification first; the filter's words narrow them as any list's. How many the filter let through.
fn inbox_groups(
    listing: &Listing,
    filter: &Filter,
    closed: &HashMap<String, bool>,
) -> (Vec<GroupMessage>, usize) {
    let mut groups = Vec::new();
    let mut matched = 0;
    for (key, name, unread, kind) in [
        ("inbox:unread", "Unread", true, "unread"),
        ("inbox:read", "Read", false, "read"),
    ] {
        let mut found: Vec<(&Issue, &Note)> = listing
            .issues
            .iter()
            .filter(|issue| filter.matches(issue))
            .filter_map(|issue| Some((issue, listing.notes.get(&issue.id)?)))
            .filter(|(_, note)| note.unread == unread)
            .collect();
        if found.is_empty() {
            continue;
        }
        found.sort_by(|(a, x), (b, y)| {
            y.at.cmp(&x.at)
                .then_with(|| a.identifier.cmp(&b.identifier))
        });
        // (The read ones are folded at first where there are unread ones to read.)
        let any_unread = listing.notes.values().any(|note| note.unread);
        let folded = filter.is_empty() && closed.get(key).copied().unwrap_or(!unread && any_unread);
        matched += found.len();
        groups.push(GroupMessage {
            key: key.to_owned(),
            name: name.to_owned(),
            kind,
            count: found.len(),
            closed: folded,
            rows: if folded {
                Vec::new()
            } else {
                found
                    .into_iter()
                    .map(|(issue, note)| row_noted(issue, &Scope::Inbox, Some(note)))
                    .collect()
            },
            projects: Vec::new(),
        });
    }
    (groups, matched)
}

/// The key of a group, which the page names it by when it folds it.
fn key_of(group: &Group<'_>) -> String {
    format!("{}:{}", group.kind.name(), group.name)
}

/// What the page is to draw, from `state`.
pub fn snapshot(state: &State) -> Snapshot {
    let scope = &state.view.scope;
    // The words of a search were sent to Linear, whose ranking is not a text match: nothing found is
    // let go of for not having them.
    let filter = match scope {
        Scope::Search(_) => Filter::new(""),
        _ => Filter::new(&state.view.filter),
    };
    let mut groups = Vec::new();
    let mut matched = 0;
    let held = state.held(scope, &state.view.filters);
    if let Some(listing) = held.filter(|_| *scope == Scope::Projects) {
        (groups, matched) = project_groups(
            listing,
            &state.view.filter,
            &state.view.closed,
            &today(state),
        );
    } else if let Some(listing) = held.filter(|_| *scope == Scope::Inbox) {
        (groups, matched) = inbox_groups(listing, &filter, &state.view.closed);
    } else if let Some(listing) = held {
        for found in group(&listing.issues, &filter) {
            let key = key_of(&found);
            // A filter shows what it finds: no group is folded over a match.
            let closed = filter.is_empty()
                && state
                    .view
                    .closed
                    .get(&key)
                    .copied()
                    .unwrap_or_else(|| found.folded_at_first());
            matched += found.issues.len();
            groups.push(GroupMessage {
                key,
                name: found.name.to_owned(),
                kind: found.kind.name(),
                count: found.issues.len(),
                closed,
                rows: if closed {
                    Vec::new()
                } else {
                    found.issues.iter().map(|issue| row(issue, scope)).collect()
                },
                projects: Vec::new(),
            });
        }
    }
    let counts = state.lists.as_ref().map_or(
        Counts {
            mine: 0,
            mine_cut: false,
            shown: 0,
            shown_cut: false,
            shown_open: 0,
        },
        |lists| Counts {
            mine: lists.mine.issues.len(),
            mine_cut: lists.mine.truncated,
            shown: held.map_or(0, |listing| {
                if *scope == Scope::Projects {
                    listing.projects.len()
                } else {
                    listing.issues.len()
                }
            }),
            shown_cut: held.is_some_and(|listing| listing.truncated),
            // (For the inbox, the unread ones.)
            shown_open: held.map_or(0, |listing| match scope {
                Scope::Inbox => listing.notes.values().filter(|note| note.unread).count(),
                Scope::Projects => listing
                    .projects
                    .iter()
                    .filter(|project| !projects::closed(&project.status.kind))
                    .count(),
                _ => listing.open(),
            }),
        },
    );
    // The list the page looks at: here, or on its way, or one Linear could not tell.
    let listing = match (&state.lists, held) {
        (None, _) => "loading",
        (Some(_), Some(_)) => "ready",
        (Some(_), None) if state.refreshing || state.refresh_wanted_now() => "loading",
        (Some(_), None) => "failed",
    };
    let catalog = CatalogMessage {
        loaded: state.names.is_some(),
        error: state.names_error.as_ref().map(|error| ErrorMessage {
            kind: error.kind(),
            message: error.to_string(),
        }),
        items: state
            .names
            .as_deref()
            .unwrap_or_default()
            .iter()
            .map(item)
            .collect(),
    };
    Snapshot {
        generation: state.generation(),
        loaded: state.lists.is_some(),
        // (Asked to and not begun is asked too: a page told in between that Linear is not asked puts
        // out the line it lit when the person pressed Refresh, and takes the lists that then come for
        // ones nobody waited for. Not where there is no key: nothing will ask.)
        refreshing: state.refreshing || (state.refresh_wanted_now() && state.key.is_some()),
        error: state.error.as_ref().map(|error| ErrorMessage {
            kind: error.kind(),
            message: error.to_string(),
        }),
        scope: scope.kind(),
        list_id: scope.id().map(str::to_owned),
        listing,
        filters: FiltersMessage::from(&state.view.filters),
        filter: state.view.filter.clone(),
        counts,
        matched,
        groups,
        updated: state.updated,
        organization: state
            .lists
            .as_ref()
            .map(|lists| lists.viewer.organization.name.clone()),
        person: state.lists.as_ref().map(|lists| lists.viewer.name.clone()),
        inbox_unread: inbox_unread(state),
        working: state
            .working
            .iter()
            .map(|(id, working)| {
                (
                    id.clone(),
                    WorkingMessage {
                        agent: working.agent,
                        idle: working.idle,
                        pane: working.pane.clone(),
                    },
                )
            })
            .collect(),
        catalog,
    }
}

/// How long a thread of the topic waits before it looks whether it is cancelled.
const LOOK: Duration = Duration::from_millis(500);

pub fn topic(options: Options, session: &Arc<Session>) -> Options {
    let session = Arc::clone(session);
    options.topic("issues", move |_, subscription| {
        let session = Arc::clone(&session);
        let feed = subscription.clone();
        let waker = Arc::clone(&session);
        // Whoever listens wants the lists: they are asked for if they are not yet.
        session.begin();
        // The thread waits on the session, not on the feed: the end of the subscription wakes it.
        subscription.on_end(move || waker.wake());
        thread::Builder::new()
            .name("linearpen-issues".to_owned())
            .spawn(move || {
                // What the session holds as it is when the page subscribes, and then each change.
                let mut seen = None;
                while !feed.is_cancelled() {
                    let generation = session.generation();
                    if seen != Some(generation) {
                        seen = Some(generation);
                        let message = snapshot(&session.state());
                        if let Ok(value) = serde_json::to_value(message) {
                            feed.push(value);
                        }
                    }
                    session.wait_change(generation, LOOK);
                }
            })
            .map(drop)
            .map_err(|why| {
                ViewError::with_message("internal", format!("the issues cannot be watched: {why}"))
            })
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::linear::types::fixture_issue;

    /// A transport that is never asked: the session holds no key.
    struct Never;

    impl crate::linear::Transport for Never {
        fn post(
            &self,
            _: &crate::linear::Key,
            _: &str,
        ) -> Result<crate::linear::transport::Reply, crate::linear::Error> {
            Err(crate::linear::Error::Unreachable("not asked".to_owned()))
        }
    }

    #[test]
    fn a_list_told_after_linear_was_asked_for_and_before_the_asking_began_says_it_is_asked() {
        let session = |key: Option<&str>| {
            Session::new(
                Arc::new(Never),
                crate::state::Paths {
                    config: None,
                    state: None,
                },
                key,
                Duration::from_secs(3600),
            )
        };
        // With a key: the page goes to the inbox, which is asked for, and nothing has begun to ask (no
        // worker runs here). What is told then says Linear is asked.
        let with_key = session(Some("lin_api_test"));
        assert!(!snapshot(&with_key.state()).refreshing);
        with_key.set_view(None, Some(Scope::Inbox), None, None, None);
        assert!(with_key.state().refresh_wanted_now());
        assert!(snapshot(&with_key.state()).refreshing);
        // With none nothing will ask, and nothing says it is.
        let without = session(None);
        without.set_view(None, Some(Scope::Inbox), None, None, None);
        assert!(!snapshot(&without.state()).refreshing);
    }

    #[test]
    fn what_is_told_after_a_change_carries_a_higher_generation_than_what_was_told_before_it() {
        let session = Session::new(
            Arc::new(Never),
            crate::state::Paths {
                config: None,
                state: None,
            },
            None,
            Duration::from_secs(3600),
        );
        // Told twice with nothing changed between: the same telling.
        let before = snapshot(&session.state());
        assert_eq!(snapshot(&session.state()).generation, before.generation);
        // The page goes to another list: what is told from then on is later than what was told before,
        // on whichever thread it is told.
        session.set_view(None, Some(Scope::All), None, None, None);
        let after = snapshot(&session.state());
        assert!(after.generation > before.generation);
        assert_eq!((before.scope, after.scope), ("mine", "all"));
        let told = serde_json::to_value(&after).expect("JSON");
        assert_eq!(told["generation"], after.generation);
    }

    #[test]
    fn a_projects_lateness_and_the_years_of_its_days_are_the_persons_day_s() {
        let value: serde_json::Value =
            serde_json::from_str(include_str!("../../../test/stand-in/projects.json")).unwrap();
        let limits: crate::linear::projects::Project =
            serde_json::from_value(value["data"]["projects"]["nodes"][1].clone()).unwrap();
        assert_eq!(limits.name, "Public API limits");
        // Its target is Nov 20: on that day it is not late, the day after it is.
        let on = project_line(&limits, "2026-11-20");
        assert!(!on.late);
        assert_eq!(on.target.as_deref(), Some("Nov 20"));
        let after = project_line(&limits, "2026-11-21");
        assert!(after.late);
        // A year later its days say their year.
        assert_eq!(
            project_line(&limits, "2027-01-02").target.as_deref(),
            Some("Nov 20 2026")
        );
        assert!(crate::model::projects::is_day("2026-11-24"));
        for not in [
            "2026-11-24T00:00:00Z",
            "2026-13-01",
            "26-11-24",
            "2026/11/24",
            "",
        ] {
            assert!(!crate::model::projects::is_day(not), "{not}");
        }
    }

    #[test]
    fn a_row_tells_the_ids_of_what_the_issue_is_of_and_in() {
        let value = serde_json::to_value(row(&fixture_issue(), &Scope::Mine)).unwrap();
        assert_eq!(value["teamId"], "team-acm");
        assert_eq!(value["stateId"], "s1");
        assert_eq!(value["assigneeId"], "u-ada");
        assert!(value["projectId"].is_null());
        assert_eq!(value["labels"][0]["id"], "l-api");
        // Whose it is is said in the list of all issues alone; the id always.
        assert!(value["assignee"].is_null());
    }
}

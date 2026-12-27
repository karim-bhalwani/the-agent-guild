# Data privacy MCP server: user guide

Get Copilot's help with your database **without showing it your data**.

Copilot sees table and column names, writes the SQL, and checks it. You run the
query and keep the results.

```mermaid
flowchart LR
    C["Copilot"] <-->|"asks about structure"| S["tag-data-privacy<br/>MCP server"]
    S <-->|"names and types, no rows"| D[("Your database")]
    C -->|"checked SQL"| Y["You"]
    Y -->|"run it yourself"| D
```

## What you can do

| You want to | Ask Copilot |
| --- | --- |
| See what is in a database | "List the tables in sales." |
| Get a query | "Write a query for monthly order totals by city. Check it before you give it to me." |
| Try an idea safely | "Create synthetic data for customers and orders, and test the query on it." |
| Share a few real numbers | "Read the extract orders_by_region.csv." |

Use the `data-analyst` agent for the best results. Replace `sales` with your own
source name.

## Set up

```mermaid
flowchart LR
    A["1. Register the<br/>MCP server"] --> B["2. Save your<br/>connection string"]
    B --> C["3. Name your<br/>database"]
    C --> D["4. Register again<br/>and test"]
```

You need TAG's normal requirements and:

- [uv](https://docs.astral.sh/uv/)
- Microsoft ODBC Driver 17 or 18, for SQL Server or Azure SQL

### 1. Register the MCP server

In the TAG release folder, run:

```powershell
pwsh -NoProfile -File .\install.ps1 -RegisterMcp
```

This also turns on [privacy mode](#privacy-mode).

### 2. Save your connection string

Save it as a Windows environment variable, never in a file:

1. Open Start and search for **Edit environment variables for your account**.
2. Under **User variables**, select **New**.
3. Name it, for example `TAG_DP_SALES_CONNECTION`.
4. Paste your connection string as the value. For example:

   ```text
   Driver={ODBC Driver 18 for SQL Server};Server=<server>;Database=<database>;Trusted_Connection=yes;Encrypt=yes
   ```

   This signs in with your Windows account, so there is no password to protect.

   **Only if you need a database login,** use `Uid=<user>;Pwd=<password>` in place
   of `Trusted_Connection=yes`. Windows then gives that password to every program
   you start, Copilot's terminal included. TAG masks it in command output only
   when the variable's name starts with `TAG_DP_`.

Use a read-only account if you have one. When the account can change data, the
server says so with the list of tables.

### 3. Connect your database

Open `%USERPROFILE%\.copilot\tag-data-privacy\config.json` and add your source:

```json
{
  "version": 1,
  "data_sources": {
    "sales": {
      "engine": "sqlserver",
      "connection_string_env": "TAG_DP_SALES_CONNECTION"
    }
  }
}
```

`sales` is the name you will use in chat. Write the **variable name** here, not
the connection string. Save the file.

For a SQLite file, use `"engine": "sqlite"` and `"path_env"`, and store the file
path in the variable. See the [full example](tag-data-privacy/config.example.json).

### 4. Finish and test

1. Close VS Code and Copilot CLI.
2. Run the command from step 1 again.
3. Open VS Code, choose the `data-analyst` agent, and ask:

   ```text
   List my data sources and the tables in sales.
   ```

If you see your tables, you are ready.

## Use a CSV extract

Use this when Copilot needs some real numbers.

```mermaid
flowchart LR
    Q["You run<br/>the query"] --> R["You remove<br/>personal columns"]
    R --> F["CSV in the<br/>extracts folder"]
    F --> K{"MCP server checks<br/>the whole file"}
    K -->|"clean"| C["Copilot<br/>reads it"]
    K -->|"something personal"| X["File refused"]
```

1. Run your query and remove personal columns, such as names and emails.
2. Save the result as a comma-separated UTF-8 CSV file with a header row.
3. Put it in `%USERPROFILE%\.copilot\tag-data-privacy\extracts`.
4. Ask Copilot to read the extract by name.

The server checks the whole file first. If it finds something like an email,
phone number, SIN, or card number, it refuses the file.

> **Check for names yourself.** The server cannot recognize people's names or
> other personal details in free text.

## Privacy mode

Privacy mode stops Copilot from querying your databases directly, for example
through the VS Code mssql extension, `sqlcmd`, or another database MCP server.
You can still use those tools yourself. If TAG's guard cannot run, database
tools are blocked rather than let through.

```mermaid
flowchart LR
    C["Copilot"] -->|"direct query"| G{"Privacy mode"}
    G -->|"refused"| X["Use the MCP server instead"]
    C -->|"asks about structure"| S["tag-data-privacy<br/>MCP server"]
    Y["You"] -->|"any query"| D[("Your database")]
    S -->|"names and types only"| D
```

| To | Run, then start a new chat |
| --- | --- |
| Turn it off | `pwsh -NoProfile -File .\install.ps1 -RegisterMcp -BlockMssqlTool:$false` |
| Turn it on | `pwsh -NoProfile -File .\install.ps1 -RegisterMcp -BlockMssqlTool` |

## Fix a problem

| You see | What to do |
| --- | --- |
| No `tag-data-privacy` tools | Close and reopen VS Code. If they are still missing, repeat step 1. |
| No data sources | Check that you saved `config.json`, then repeat step 4. |
| `config_unavailable` | `config.json` has a mistake. Compare it with the example in step 3, then restart VS Code. |
| `config_env_missing` | The environment variable is missing or has a different name. Fix it, then repeat step 4. |
| `budget_exceeded` | The server stops after 500 calls. Restart VS Code, or raise `max_calls_per_process` in `config.json`. |
| `error=40613` | Your Azure SQL database is waking up. Try again in a minute. |
| Another `metadata_failed` error | Check the connection string, the network, and that the ODBC driver is installed. |
| `pii_detected` or `blocked_column` | The message gives the column number. Remove or rename that column. |
| `extract_unsupported` | Save the file as a comma-separated UTF-8 CSV with a unique name for each column. |
| Setup is slow or times out | Antivirus may be scanning the new files. Try again. Do not turn antivirus off; ask your administrator about excluding `%USERPROFILE%\.copilot\tag-data-privacy\.venv`. |

### A safe column is refused

By default, any column containing the word `name` is refused, even
`product_name`. Rename the column in your file, or change the lists in
`config.json`:

- `blocked_column_names` matches anywhere in a word: `name` blocks `FullName`.
- `blocked_column_words` matches whole words only: `sin` blocks `cust_sin`, not
  `basin`.

Your list replaces the default one, so start from the
[full example](tag-data-privacy/config.example.json). Use letters, digits,
spaces, `_`, and `-` only, then restart VS Code.

Long ID numbers can also look like a SIN or card number. Leave those columns out.

## Know the limits

This tool lowers the risk of sharing personal data. It is not database security.

- **Pasted data is not checked.** Share a summary in chat, not rows.
- **Copilot could still reach an extract another way.** Privacy mode blocks
  terminal commands that name the `extracts` folder, and hides file views and
  searches from it, but not every route. Keep only cleaned files there.
- **Privacy mode has gaps.** It can miss compiled programs, scripts outside your
  project folder, and a database MCP server whose name does not say which
  database it uses.
- **Synthetic data is fake.** Use it to test a query, never to draw conclusions.
- **Synthetic data uses SQLite.** Some T-SQL may need small changes.
- **On-premises SQL Server has not been tested yet.** Azure SQL has.

## See what it allowed

TAG keeps a local record of each tool call: the tool, whether it was allowed, and
the reason. It holds no query, table, or source name. To see the totals, open the
[Observe dashboard](https://github.com/karim-bhalwani/the-agent-guild/blob/main/hooks/the-agent-guild-observe/README.md).

## Upgrade or remove

**Upgrade:** close VS Code and Copilot CLI, then run the new release's
`install.ps1 -RegisterMcp`. Your configuration and files are kept.

**Remove:** this also turns off privacy mode, and keeps your files.

```powershell
pwsh -NoProfile -File .\install.ps1 -UnregisterMcp
```

To remove all of TAG, use `-Uninstall` instead.

## All nine tools

Copilot picks these for you.

| Tool | What it does |
| --- | --- |
| `list_sources` | Lists your data sources |
| `list_tables` | Lists tables and views |
| `describe_table` | Shows columns, types, and keys |
| `list_relationships` | Shows how tables connect |
| `check_query` | Checks SQL without running it |
| `create_synthetic` | Makes fake data from the table structure |
| `query_synthetic` | Runs a query on the fake data |
| `list_extracts` | Lists your CSV files |
| `read_extract` | Checks a CSV file, then reads it |

Want to know how it works inside? See the
[architecture guide](https://github.com/karim-bhalwani/the-agent-guild/blob/main/docs/architecture.md).

If you use a custom Copilot profile (`COPILOT_HOME`), replace
`%USERPROFILE%\.copilot` with that folder.

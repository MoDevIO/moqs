import Quickshell

// A list's model that keeps each row while its key is there. ScriptModel does that, but leaves a
// row that moves with the data it had, so the rows are moved first and then given theirs.
// Set rows, not values; `updated` comes once both are done.
ScriptModel {
    id: root

    property var rows: []

    signal updated

    function apply(): void {
        const known = {};
        for (const row of values)
            known[row[objectProp]] = row;
        // In the new order, still with the old data.
        values = rows.map(row => known[row[objectProp]] ?? row);
        values = rows;
        updated();
    }

    objectProp: "key"
    onRowsChanged: apply()
}

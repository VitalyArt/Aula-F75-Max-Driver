(() => {
    const demo = document.querySelector(".keyboard-demo");
    const modes = demo.querySelector(".demo-modes");
    const board = demo.querySelector(".keyboard-board");
    const deck = board.querySelector(".keyboard-deck");
    const hint = demo.querySelector(".demo-hint");
    const rows = Array.from(deck.querySelectorAll(".key-row"), row => Array.from(row.querySelectorAll("button")));
    const keys = rows.flat();
    let tabStop = keys[0];
    let litKey;

    function moveTabStop(key) {
        tabStop.tabIndex = -1;
        tabStop = key;
        tabStop.tabIndex = 0;
    }

    function applyEffect(effect) {
        const reactive = effect === "reactive";
        demo.dataset.effect = effect;
        board.setAttribute("role", reactive ? "group" : "img");
        keys.forEach(key => {
            key.disabled = !reactive;
            key.tabIndex = -1;
        });
        hint.hidden = !reactive;
        if (reactive) {
            moveTabStop(tabStop);
            board.setAttribute("aria-describedby", hint.id);
        } else {
            board.removeAttribute("aria-describedby");
        }
        litKey?.classList.remove("is-lit");
        litKey = undefined;
    }

    modes.addEventListener("change", event => applyEffect(event.target.value));
    deck.addEventListener("click", event => {
        const key = event.target.closest("button");
        if (!key || key.disabled) return;
        moveTabStop(key);
        litKey?.classList.remove("is-lit");
        key.classList.add("is-lit");
        litKey = key;
    });
    deck.addEventListener("keydown", event => {
        const key = event.target;
        const rowIndex = rows.findIndex(row => row.includes(key));
        if (rowIndex < 0 || !event.key.startsWith("Arrow")) return;

        const center = button => button.offsetLeft + button.offsetWidth / 2;
        const row = rows[rowIndex];
        const column = row.indexOf(key);
        let next;
        switch (event.key) {
        case "ArrowLeft": next = row[column - 1]; break;
        case "ArrowRight": next = row[column + 1]; break;
        case "ArrowUp":
        case "ArrowDown": {
            const neighboring = rows[rowIndex + (event.key === "ArrowUp" ? -1 : 1)];
            next = neighboring?.reduce((closest, candidate) =>
                Math.abs(center(candidate) - center(key)) < Math.abs(center(closest) - center(key)) ? candidate : closest
            );
            break;
        }
        }
        event.preventDefault();
        if (next) {
            moveTabStop(next);
            next.focus();
        }
    });

    modes.hidden = false;
    applyEffect(modes.querySelector(":checked").value);
})();

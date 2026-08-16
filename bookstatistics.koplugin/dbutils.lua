local SQ3 = require("lua-ljsqlite3/init")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local util = require("util")
local ffiUtil = require("ffi/util")
local _ = require("gettext")
local C_ = _.pgettext
local N_ = _.ngettext
local T = ffiUtil.template

local db_location = DataStorage:getSettingsDir() .. "/bookstatistics.sqlite3"
local statistic_db_location = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
local cache_db_location = DataStorage:getSettingsDir() .. "/bookinfo_cache.sqlite3"

local dbutils = {}




function dbutils.checkInitDatabase()
    local conn = SQ3.open(db_location)

    if not conn:exec("PRAGMA table_info('book_completed');") then
        UIManager:show(ConfirmBox:new{
            text = _("Do you want to create an empty database?"),
            cancel_text = _("Close"),
            cancel_callback = function()
                return
            end,
            ok_text = _("Create"),
            ok_callback = function()
                local conn_new = SQ3.open(db_location)

                dbutils.createDB(conn_new)
                conn_new:close()
                UIManager:show(InfoMessage:new{text =_("A new empty database has been created."), timeout = 3 })
            end,
        })
    end
    conn:close()
end



function dbutils.createDB(conn)

    -- Make it WAL, if possible
    if Device:canUseWAL() then
        conn:exec("PRAGMA journal_mode=WAL;")
    else
        conn:exec("PRAGMA journal_mode=TRUNCATE;")
    end

    conn:exec([[
        CREATE TABLE IF NOT EXISTS book_completed
            (
                id integer PRIMARY KEY autoincrement,
                read_count integer NOT NULL DEFAULT 1,
                completed integer NOT NULL DEFAULT 0,
                completed_ts integer NOT NULL DEFAULT 0,
                ignore integer NOT NULL DEFAULT 0,
                title text,
                authors text,
                path text,
                pages integer NOT NULL DEFAULT 0

            );
    ]])

    conn:exec([[
        CREATE TABLE IF NOT EXISTS year_goal
            (
                year integer PRIMARY KEY,
                goal integer
            );
    ]])

    conn:exec([[
        CREATE TABLE IF NOT EXISTS month_statistics
            (
                id integer PRIMARY KEY autoincrement,
                year integer,
                month integer,
                pages_read integer NOT NULL DEFAULT 0,
                time_reading integer NOT NULL DEFAULT 0
            );
    ]])

end


-- Отметка игнорирования

function dbutils.getIgnoreMark(data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        SELECT ignore
        FROM book_completed
        WHERE title = ? AND authors = ?
        LIMIT 1;
    ]])

    smth:reset():bind(data.title, data.authors)
    local row = smth:step()
    local isIgnored = row and row[1]


    conn:close()
    return isIgnored
end



function dbutils.toggleIgnoreMark(isIgnored, data)
    if isIgnored == 0 then
        isIgnored = 1
    else
        isIgnored = 0
    end
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        UPDATE book_completed
        SET ignore = ?
        WHERE title = ? AND authors = ?
    ]])

    smth:reset():bind(isIgnored, data.title, data.authors):step()


    conn:close()
end



function dbutils.deleteLastCompletionMark(data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        UPDATE book_completed
        SET completed = 0
        WHERE title = ? AND authors = ? AND completed = 1 AND read_count = (
            SELECT max(read_count) FROM book_completed WHERE title = ? AND authors = ?
        );
    ]])

    smth:reset():bind(data.title, data.authors, data.title, data.authors):step()

    conn:close()
end



function dbutils.getNumOfSessions(data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        SELECT max(read_count) 
        FROM book_completed 
        WHERE title = ? AND authors = ?
    ]])

    smth:reset():bind(data.title, data.authors)
    local row = smth:step()
    local max_read_count = row and row[1]




    conn:close()

    if max_read_count ~= nil then
        return tonumber(max_read_count)
    else
        return 0
    end
end




-- Выполняется, когда книга отмечена как прочитанная в коридере (любым из стандартных способов)
function dbutils.onBookMarkedAsComplete(data)
    local ts = os.time()

    -- Проверить, есть ли запись о книге
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        SELECT completed
        FROM book_completed
        WHERE title = ? AND authors = ? AND read_count = (
            SELECT max(read_count) FROM book_completed 
            WHERE title = ? AND authors = ?
        );
    ]])

    smth:reset():bind(data.title, data.authors, data.title, data.authors)
    local row = smth:step()
    local existing_stat = row and row[1]
    
    if existing_stat == nil then

        -- Запись о книге не существует, добавляем новую

        local smth = conn:prepare([[
            INSERT INTO book_completed
            VALUES (NULL, 1, 1, ?, 0, ?, ?, ?, ?);
        ]])

        smth:reset()
            :bind(ts, data.title, data.authors, data.path, data.pages)
            :step()

    elseif existing_stat == 0 then
        -- Статистика завершения для этой книги существует, надо обновить статус и поставить выбранную дату


        local smth = conn:prepare([[
            UPDATE book_completed
            SET completed = 1, completed_ts = ?
            WHERE title = ? AND authors = ? AND read_count = (
                SELECT max(read_count) FROM book_completed 
                WHERE title = ? AND authors = ?
            );
        ]])

        smth:reset()
            :bind(ts, data.title, data.authors, data.title, data.authors)
            :step()



    end
    conn:close()
end





function dbutils.generateIgnoredFoldersClause(ignored_folders)
    local clauses = {}
    for i = 1, #ignored_folders do
        local escaped_path = string.gsub(ignored_folders[i], "'", "''")
        table.insert(clauses, [[path NOT LIKE ']] .. escaped_path .. [[%%' ]])
    end

    local ignored_clause = ""
    if #clauses > 0 then
        ignored_clause = [[AND ignore = 0 AND ]] .. table.concat(clauses, [[ AND ]])
    end
    return ignored_clause
end

function dbutils.getBookCompleteColumns(ignored_folders)

    local ignored_clause = dbutils.generateIgnoredFoldersClause(ignored_folders)
    
    local sql = [[
        SELECT 
            CAST(id as text), 
            read_count,
            completed_ts,
            ignore,
            title, 
            authors, 
            path, 
            CAST(pages as text)
        FROM book_completed 
        WHERE completed = 1
        ]] .. ignored_clause .. [[
        
        ORDER  BY completed_ts DESC;
    ]]

    local conn = SQ3.open(db_location)
    local columns = conn:exec(sql)
    conn:close() 
    return columns
end




function dbutils.getAllBookPaths()

    local sql = [[
        SELECT 
            CAST(id as text), 
            title, 
            authors, 
            path 
        FROM book_completed;
    ]]

    local conn = SQ3.open(db_location)
    local columns = conn:exec(sql)
    conn:close() 
    return columns
end



function dbutils.setBookPath(id, new_path)
    -- Этот метод используется для обработки книг, которые уже были извлечены из БД, так что нам не нужно проверять их существование
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        UPDATE book_completed
        SET path = ?
        WHERE id = ?
    ]])

    smth:reset():bind(new_path, id):step()




    conn:close() 
end






function dbutils.getBookCompleteColumnsIgnored(ignored_folders)

    local clauses = {}
    for i = 1, #ignored_folders do
        local escaped_path = string.gsub(ignored_folders[i], "'", "''")
        table.insert(clauses, [[path LIKE ']] .. escaped_path .. [[%%' ]])
    end

    local ignored_clause = ""
    if #clauses > 0 then
        ignored_clause = [[ AND ( ignore = 1 OR ]] .. table.concat(clauses, [[ OR ]]) .. [[ ) ]]
    end
    
    local sql = [[
        SELECT 
            CAST(id as text), 
            read_count,
            completed_ts,
            ignore,
            title, 
            authors, 
            path, 
            CAST(pages as text)
        FROM book_completed 
        WHERE completed = 1 
        ]] .. ignored_clause .. [[
        
        ORDER  BY completed_ts DESC;
    ]]

    local conn = SQ3.open(db_location)
    local columns = conn:exec(sql)
    conn:close() 
    return columns
end







function dbutils.setYearlyGoal(year, goal)
    local conn = SQ3.open(db_location)
    conn:exec([[
        REPLACE INTO year_goal
        (year, goal)
        VALUES (]] .. year .. [[, ]] .. goal .. [[)
    ]])
    conn:close()
end





function dbutils.getYearlyGoal(year)
    local conn = SQ3.open(db_location)
    local goal = conn:rowexec([[
        SELECT goal
        FROM year_goal
        WHERE year = ]] .. year .. [[;
    ]])
    conn:close()
    if goal == nil then
        goal = 0
    end
    return goal
end








function dbutils.removeLastBookReading(data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        DELETE FROM book_completed
        WHERE title = ? AND authors = ? AND read_count = (
            SELECT max(read_count) FROM book_completed WHERE title = ? AND authors = ?
        )
    ]])

    smth:reset():bind(data.title, data.authors, data.title, data.authors):step()


    conn:close()
end






function dbutils.addNewBookReading(data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        INSERT INTO book_completed
        VALUES (NULL, (
            SELECT max(read_count) FROM book_completed 
            WHERE title = ? AND authors = ?
        ) + 1, 0, 0, 0, ?, ?, ?, ?);
    ]])

    smth:reset():bind(data.title, data.authors, data.title, data.authors, data.path, data.pages):step()
    conn:close()
end











-- Проверяем, есть ли книга в прочитанном

function dbutils.bookInCompletedHistory(data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        SELECT completed
        FROM book_completed
        WHERE title = ? AND authors = ? AND read_count = (
            SELECT max(read_count) FROM book_completed 
            WHERE title = ? AND authors = ?
        );
    ]])

    smth:reset():bind(data.title, data.authors, data.title, data.authors)
    local row = smth:step()
    local book_completed = row and row[1]




    conn:close()

    if book_completed ~= nil and book_completed ~= 0 then
        return true
    else
        return false
    end
end










function dbutils.updateCompletionDateForSelectedSession(ts, data)
    -- Этот метод используется только из режима просмотра списка прочитанных, поэтому мы можем быть уверены, 
    -- что запись о книге существует, нам не нужно дополнитеьно её проверять
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        UPDATE book_completed
        SET completed = 1, completed_ts = ?
            WHERE title = ? AND authors = ? AND read_count = ?
    ]])

    smth:reset():bind(ts, data.title, data.authors, data.read_count):step()



    conn:close() 
end





function dbutils.updateLastSessionCompletionDate(ts, data)
    local conn = SQ3.open(db_location)

    local smth = conn:prepare([[
        UPDATE book_completed
        SET completed = 1, completed_ts = ?
        WHERE title = ? AND authors = ? 
        AND read_count = (
            SELECT max(read_count) FROM book_completed 
            WHERE title = ? AND authors = ?
        );
    ]])

    smth:reset():bind(ts, data.title, data.authors, data.title, data.authors):step()



    conn:close() 
end






function dbutils.setBookCompletionDate(ts, data)

    -- Проверить, есть ли запись о книге
    local conn = SQ3.open(db_location)
    local title = data.title or ""
    local authors = data.authors or ""
    local path = data.path or ""
    local pages = data.pages or 0



    local smth = conn:prepare([[
        SELECT completed
        FROM book_completed
        WHERE title = ? AND authors = ? AND read_count = (
            SELECT max(read_count) FROM book_completed 
            WHERE title = ? AND authors = ?
        );
    ]])

    smth:reset():bind(title, authors, title, authors)
    local row = smth:step()
    local existing_stat = row and row[1]



    
    if existing_stat == nil then

        -- Запись о книге не существует, добавляем новую

        local smth = conn:prepare([[
            INSERT INTO book_completed
            VALUES (NULL, 1, 1, ?, 0, ?, ?, ?, ?);
        ]])

        smth:reset()
            :bind(ts, title, authors, path, pages)
            :step()

    else

        -- Статистика завершения для этой книги существует, надо обновить статус и поставить выбранную дату


        local smth = conn:prepare([[
            UPDATE book_completed
            SET completed = 1, completed_ts = ?
            WHERE title = ? AND authors = ? AND read_count = (
                SELECT max(read_count) FROM book_completed 
                WHERE title = ? AND authors = ?
            );
        ]])

        smth:reset()
            :bind(ts, title, authors, title, authors)
            :step()


    end

    conn:close()
end









function dbutils.getMonthPagesSinceDate(date)
    local stat_conn = SQ3.open(statistic_db_location)
    current_month_pages = stat_conn:rowexec(string.format(
        [[
            SELECT COUNT(*)
            FROM   (
                SELECT strftime('%%Y-%%m', start_time, 'unixepoch', 'localtime')     AS dates,
                        start_time
                FROM   page_stat
                WHERE  start_time >= %d
                GROUP  BY id_book, page, dates
            )
            GROUP  BY dates
            ORDER  BY dates ASC;
        ]],
        date
    ))
    stat_conn:close()
    return current_month_pages
end













function dbutils.getMonthStatisticsBeforeDate(date)
    local stat_conn = SQ3.open(statistic_db_location)
    local result_months = stat_conn:exec(string.format(
        [[
            SELECT dates,
                CAST(count(*) AS text)             AS pages,
                CAST(sum(sum_duration) AS text)    AS durations,
                start_time
            FROM   (
                        SELECT strftime('%%Y-%%m', start_time, 'unixepoch', 'localtime')     AS dates,
                                sum(duration)                                                 AS sum_duration,
                                start_time
                        FROM   page_stat
                        WHERE  start_time < %d
                        GROUP  BY id_book, page, dates
                )
            GROUP  BY dates
            ORDER  BY dates ASC;
        ]],
        date
    ))
    stat_conn:close()
    return result_months
end









function dbutils.getMonthStatisticsBetweenDates(start_date, end_date)
    local stat_conn = SQ3.open(statistic_db_location)
    local result_months = stat_conn:exec(string.format(
        [[
            SELECT dates,
                CAST(count(*) AS text)             AS pages,
                CAST(sum(sum_duration) AS text)    AS durations,
                start_time
            FROM   (
                        SELECT strftime('%%Y-%%m', start_time, 'unixepoch', 'localtime')     AS dates,
                            sum(duration)                                                    AS sum_duration,
                            start_time
                        FROM   page_stat
                        WHERE  start_time BETWEEN %d AND %d
                        GROUP  BY id_book, page, dates
                )
            GROUP  BY dates
            ORDER  BY dates ASC;
        ]],
        start_date, 
        end_date
    ))
    stat_conn:close()
    return result_months
end






function dbutils.saveCalculatedMonthStats(result_months)
    local months = result_months[1]
    local months_pages = result_months[2]
    local durations = result_months[3]

    local conn = SQ3.open(db_location)

    for i = 1, #months do
        local pages = months_pages[i]
        local duration = durations[i]
        local month_name = months[i]
        local year_string = string.sub(month_name, 1, 4)
        local month_string = string.sub(month_name, 6, 7)

        if string.sub(month_string, 1, 1) == 0 then
            month_string = string.sub(month_string, 2, 2)
        end

        conn:exec([[
            INSERT INTO month_statistics
            VALUES (NULL, ]] .. year_string .. [[, ]] .. month_string .. [[, ]] .. pages .. [[, ]] .. duration .. [[);
        ]])
        
    end
    conn:close()
end



function dbutils.clearMonthStatisticsDB()
    local conn = SQ3.open(db_location)
    conn:exec([[
        DELETE FROM month_statistics
    ]])
    conn:exec([[
        DELETE FROM sqlite_sequence WHERE name='month_statistics'
    ]])
    conn:close()
end







function dbutils.getMonthlyPages(conn, year, month)
    monthlyPages = conn:rowexec(string.format(
        [[
            SELECT pages_read
            FROM month_statistics
            WHERE year = ]] .. tostring(year) .. [[ AND month = ]] .. tostring(month) .. [[;
        ]]
    ))
    return monthlyPages
end



function dbutils.getMonthlyBooks(conn, start_month, end_month, ignored_folders)

    local ignored_clause = dbutils.generateIgnoredFoldersClause(ignored_folders)

    local time_clause = string.format(
        "AND completed_ts BETWEEN %d AND %d", 
        start_month, 
        end_month
    )

    local sql = [[
        SELECT COUNT(*)
        FROM book_completed
        WHERE completed = 1
    ]] .. ignored_clause .. [[ AND ignore = 0 ]] .. time_clause

    local monthlyBooks = conn:rowexec(sql)
    return monthlyBooks
end













function dbutils.getDayStatisticsBetweenDates(start_date, end_date)
    local stat_conn = SQ3.open(statistic_db_location)
    local result_days = stat_conn:exec(string.format(
        [[
            SELECT dates,
                CAST(count(*) AS text)             AS pages,
                CAST(sum(sum_duration) AS text)    AS durations,
                start_time
            FROM   (
                        SELECT strftime('%%Y-%%m-%%d', start_time, 'unixepoch', 'localtime')   AS dates,
                            sum(duration)                                                      AS sum_duration,
                            start_time
                        FROM   page_stat
                        WHERE  start_time BETWEEN %d AND %d
                        GROUP  BY id_book, page, dates
                )
            GROUP  BY dates
            ORDER  BY dates ASC;
        ]],
        start_date, 
        end_date
    ))
    stat_conn:close()
    return result_days
end








function dbutils.checkLastExistingMonth()
    local conn = SQ3.open(db_location)
    local last_existing_year, last_existing_month = conn:rowexec([[
        SELECT 
        CAST(year AS INTEGER), 
        CAST(month AS INTEGER)
        FROM month_statistics
        WHERE id = (
            SELECT max(id) FROM month_statistics
        );
    ]])
    conn:close()
    return {last_existing_year, last_existing_month}
end





function dbutils.getUnopenedBookData(filepath)
    local directory, filename = util.splitFilePathName(filepath)
    local conn = SQ3.open(cache_db_location)

    local smth = conn:prepare([[
            SELECT title, authors 
            FROM bookinfo
            WHERE directory = ? AND filename = ?
        ]])

    smth:reset():bind(directory, filename)
    local row = smth:step()
    conn:close()

    local title = row[1] or ""
    local authors = row[2] or ""

    return {title = title, authors = authors}
end






function dbutils.getPathByTitleAndAuthors(title, authors)
    local conn = SQ3.open(cache_db_location)


    local smth = conn:prepare([[
            SELECT directory, filename 
            FROM bookinfo
            WHERE title = ? AND authors = ?
            LIMIT 1;
        ]])

    smth:reset():bind(title, authors)
    local row = smth:step()
    local directory = row and row[1] or ""
    local filename = row and row[2]


    conn:close()

    local path = nil
    if directory and filename then
        path = directory.. filename
    end
        
    return path
end




function dbutils.getTodayBookData(start_today_time)
    local conn = SQ3.open(statistic_db_location)
    local today_pages, today_duration = conn:rowexec(string.format(
        [[
            SELECT count(*),
                sum(sum_duration)
            FROM    (
                        SELECT sum(duration)    AS sum_duration
                        FROM   page_stat
                        WHERE  start_time >= %d
                        GROUP  BY id_book, page
                    );
        ]], 
        start_today_time
    ))
    conn:close()
    return today_pages, today_duration
end










function dbutils.getAllDays()
    local stat_conn = SQ3.open(statistic_db_location)
    local result_days = stat_conn:exec([[
        SELECT DISTINCT date(start_time, 'unixepoch', 'localtime') as days 
        FROM page_stat 
        ORDER BY days DESC
    ]])
    return result_days
end



function dbutils.getAllWeeks()
    local stat_conn = SQ3.open(statistic_db_location)
    local result_weeks = stat_conn:exec([[
        SELECT DISTINCT strftime('%Y-%W', start_time, 'unixepoch', 'localtime') as weeks 
        FROM page_stat 
        ORDER BY weeks DESC
    ]])
    return result_weeks
end








return dbutils
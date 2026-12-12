SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* =====================================================================================
   _FrontProcFavorite - GÜVENLİK ANALİZİ ÖZETİ
   - [SQLi] DÜZELTİLDİ: Şema tespiti (@MetaSQL) @DBName'i yalnızca köşeli parantezleri
     temizleyerek string literal içine koyuyordu. Tırnak kaçışlanmadığı için @DBName
     içine yazılan SQL çalıştırılabiliyordu (test edildi: enjekte edilen INSERT 3 kez çalıştı).
     Dinamik SQL kaldırıldı; OBJECT_ID artık değişkenle doğrudan çağrılıyor. Sonuç değerleri aynı.
   - Diğer tüm dinamik SQL'ler zaten QUOTENAME(@DBName) ve sp_executesql parametreleri
     kullanıyor, güvenli.
   - Notlar (davranış korunsun diye değiştirilmedi):
       * Yetki: CompanyID çağırandan geldiği gibi kabul ediliyor. Başka carinin favorileri
         okunabilir veya değiştirilebilir; çağıran katman doğrulamalı.
       * @CustomerID ve @ProductVariationID yalnızca INSERT'te saklanıyor. Filtre ve
         tekillik CompanyID + ProductID + FavoriteTypeID üzerinden yapılıyor.
       * Eşzamanlılık koruması (2601/2627 yakalama) FavoriteProduct üzerinde
         (CompanyID, ProductID, FavoriteTypeID) unique index varsa işe yarar; yoksa çift kayıt oluşabilir.
       * READ UNCOMMITTED ve NOLOCK kullanılıyor, kirli okuma mümkün.
       * @DBName köşeli parantezli gelirse ('[DB]'), şema tespiti parantezleri temizleyip tabloyu bulur
         ama QUOTENAME çift parantez ürettiği için işlemler "Invalid object name" hatası verir (test edildi).
       * @sDB değişkeni yalnızca şema tespiti ve hata mesajı için kullanılıyor.
       * @TranType NULL gelirse doğrulamalardan geçer. FavoriteProduct varsa hiçbir şey dönmez,
         yoksa boş Tran 4 şeması döner.
       * Tran 4 marka adı için Brand.Name kullanıyor. Diğer prosedürlerde marka adı
         BrandLanguage.BrandName'de; Brand tablosunda Name kolonu yoksa Tran 4 hata verir, kontrol edilmeli.
   ===================================================================================== */
ALTER PROC [dbo].[_FrontProcFavorite]
    @DBName             SYSNAME,
    @TranType           INT,
    @CompanyID          INT              = NULL,
    @ProductID          INT              = NULL,
    @ProductVariationID INT              = NULL,
    @CustomerID         UNIQUEIDENTIFIER = NULL,
    @FavoriteTypeID     TINYINT          = 1,
    @LanguageCode       VARCHAR(3)       = 'TR'
AS
BEGIN
    SET NOCOUNT ON;
    SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

    DECLARE @SQL NVARCHAR(MAX) = N'';
    DECLARE @qDB NVARCHAR(256) = QUOTENAME(@DBName);
    DECLARE @sDB NVARCHAR(256) = REPLACE(REPLACE(@DBName, N'[', N''), N']', N'');

    /* Tüm çağrılarda ortak parametre tanımı (sp_executesql) —
       değerler string birleştirme ile değil parametre olarak geçilir. */
    DECLARE @ParamDef NVARCHAR(MAX) = N'
        @CompanyID          INT,
        @ProductID          INT,
        @ProductVariationID INT,
        @CustomerID         UNIQUEIDENTIFIER,
        @FavoriteTypeID     TINYINT,
        @LanguageCode       VARCHAR(3)';

    /* ================================================================== */
    /* Parametre doğrulama                                                 */
    /* ================================================================== */
    /* TRANTYPE 0: Yardım. Desteklenen TranType listesini ve açıklamalarını döner (TranType, Description).
       CompanyID gerektirmez. */
    IF @TranType = 0
    BEGIN
        SELECT TranType, [Description]
        FROM (VALUES
            (1, N'Favoriye ekle'),
            (2, N'Favoriden çıkar (hard delete)'),
            (3, N'Toggle (ekli ise çıkar, değilse ekle)'),
            (4, N'Carinin tüm favori ürünleri (ürün detaylı)'),
            (5, N'Carinin favori ProductID listesi (hafif)')
        ) AS t (TranType, [Description]);
        RETURN;
    END

    IF @TranType NOT IN (1, 2, 3, 4, 5)
    BEGIN
        RAISERROR('Unknown TranType.', 16, 1);
        RETURN;
    END

    IF @CompanyID IS NULL
    BEGIN
        RAISERROR('CompanyID is required.', 16, 1);
        RETURN;
    END

    IF @TranType IN (1, 2, 3) AND ISNULL(@ProductID, 0) = 0
    BEGIN
        RAISERROR('ProductID is required for TranType 1, 2 and 3.', 16, 1);
        RETURN;
    END

    SET @FavoriteTypeID = ISNULL(@FavoriteTypeID, 1);

    /* ================================================================== */
    /* Dinamik şema tespiti (opsiyonel tablolar)                           */
    /* ================================================================== */
    DECLARE @hasFavorite        BIT = 0;
    DECLARE @hasBrand           BIT = 0;
    DECLARE @hasProductLanguage BIT = 0;

    /* [SQLi] ESKİ: @sDB tırnak kaçışlanmadan N'...' literal'ine eklenip sp_executesql ile çalıştırılıyordu.
       YENİ: Aynı nesne adı metni değişken olarak OBJECT_ID'ye verilir. Hiçbir metin SQL olarak çalışmaz.
       @DBName NULL ise veya DB/tablo yoksa önceki gibi 0 kalır. */
    SELECT
        @hasFavorite        = CASE WHEN OBJECT_ID(@sDB + N'.dbo.FavoriteProduct')  IS NOT NULL THEN 1 ELSE 0 END,
        @hasBrand           = CASE WHEN OBJECT_ID(@sDB + N'.dbo.Brand')            IS NOT NULL THEN 1 ELSE 0 END,
        @hasProductLanguage = CASE WHEN OBJECT_ID(@sDB + N'.dbo.ProductLanguage')  IS NOT NULL THEN 1 ELSE 0 END;

    /* FavoriteProduct tablosu yoksa:
       - Yazma işlemlerinde (1,2,3) açık hata ver (sessizce yutma).
       - Listelemede (4) doğru kolon şemasıyla boş sonuç dön. */
    IF @hasFavorite = 0
    BEGIN
        IF @TranType IN (1, 2, 3)
        BEGIN
            RAISERROR('FavoriteProduct table not found in database [%s]. Run FavoriteProduct_Table.sql first.', 16, 1, @sDB);
            RETURN;
        END

        IF @TranType = 5
        BEGIN
            SELECT CAST(NULL AS int) AS ProductID WHERE 1 = 0;
            RETURN;
        END

        SELECT CAST(NULL AS int)            AS FavoriteProductID,
               CAST(NULL AS int)            AS ProductID,
               CAST(NULL AS int)            AS ProductVariationID,
               CAST(NULL AS nvarchar(100))  AS ProductCode,
               CAST(NULL AS nvarchar(400))  AS ProductName,
               CAST(NULL AS nvarchar(200))  AS BrandName,
               CAST(NULL AS nvarchar(500))  AS ImageUrl,
               CAST(NULL AS int)            AS SortNo,
               CAST(NULL AS datetime)       AS CreateDate
        WHERE 1 = 0;
        RETURN;
    END

    /* ================================================================== */
    /* TranType 1 : Favoriye ekle (yoksa insert; varsa mevcut kaydı döner) */
    /* ================================================================== */
    /* TRANTYPE 1: Ürünü carinin favorilerine ekler. Ürün yoksa veya silinmişse 999/ProductNotFound döner.
       Kayıt zaten varsa tekrar eklemez. Dönen: FavoriteProductID, IsFavorite=1. */
    IF @TranType = 1
    BEGIN
        SET @SQL = N'
        IF NOT EXISTS (SELECT 1 FROM ' + @qDB + N'.dbo.Product WITH (NOLOCK)
                       WHERE ProductID = @ProductID AND Deleted = ''0'')
        BEGIN
            SELECT ''999'' AS ErrorCode, ''ProductNotFound'' AS Error;
            RETURN;
        END

        IF NOT EXISTS (SELECT 1 FROM ' + @qDB + N'.dbo.FavoriteProduct WITH (NOLOCK)
                       WHERE CompanyID = @CompanyID AND ProductID = @ProductID AND FavoriteTypeID = @FavoriteTypeID)
        BEGIN
            /* Eşzamanlı iki ekleme yarışırsa unique index ihlalini yut;
               kayıt zaten var demektir, mevcut durum döner. */
            BEGIN TRY
                INSERT INTO ' + @qDB + N'.dbo.FavoriteProduct
                    (CompanyID, ProductID, ProductVariationID, CustomerID, FavoriteTypeID)
                VALUES
                    (@CompanyID, @ProductID, @ProductVariationID, @CustomerID, @FavoriteTypeID);
            END TRY
            BEGIN CATCH
                IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
            END CATCH
        END

        SELECT fp.FavoriteProductID, CAST(1 AS bit) AS IsFavorite
        FROM ' + @qDB + N'.dbo.FavoriteProduct fp WITH (NOLOCK)
        WHERE fp.CompanyID = @CompanyID AND fp.ProductID = @ProductID AND fp.FavoriteTypeID = @FavoriteTypeID;';

        EXEC sp_executesql @SQL, @ParamDef,
            @CompanyID, @ProductID, @ProductVariationID, @CustomerID,
            @FavoriteTypeID, @LanguageCode;
        RETURN;
    END

    /* ================================================================== */
    /* TranType 2 : Favoriden çıkar (hard delete)                          */
    /* ================================================================== */
    /* TRANTYPE 2: Ürünü carinin favorilerinden kalıcı siler. Dönen: AffectedRows, IsFavorite=0. */
    IF @TranType = 2
    BEGIN
        SET @SQL = N'
        DELETE fp
        FROM ' + @qDB + N'.dbo.FavoriteProduct fp
        WHERE fp.CompanyID = @CompanyID AND fp.ProductID = @ProductID AND fp.FavoriteTypeID = @FavoriteTypeID;

        SELECT @@ROWCOUNT AS AffectedRows, CAST(0 AS bit) AS IsFavorite;';

        EXEC sp_executesql @SQL, @ParamDef,
            @CompanyID, @ProductID, @ProductVariationID, @CustomerID,
            @FavoriteTypeID, @LanguageCode;
        RETURN;
    END

    /* ================================================================== */
    /* TranType 3 : Toggle (ekli ise sil, değilse ekle)                    */
    /* ================================================================== */
    /* TRANTYPE 3: Toggle. Favorideyse siler (FavoriteProductID=NULL, IsFavorite=0 döner), değilse
       ürün kontrolü yapıp ekler (FavoriteProductID, IsFavorite=1 döner). */
    IF @TranType = 3
    BEGIN
        SET @SQL = N'
        IF EXISTS (SELECT 1 FROM ' + @qDB + N'.dbo.FavoriteProduct WITH (NOLOCK)
                   WHERE CompanyID = @CompanyID AND ProductID = @ProductID AND FavoriteTypeID = @FavoriteTypeID)
        BEGIN
            DELETE fp
            FROM ' + @qDB + N'.dbo.FavoriteProduct fp
            WHERE fp.CompanyID = @CompanyID AND fp.ProductID = @ProductID AND fp.FavoriteTypeID = @FavoriteTypeID;

            SELECT CAST(NULL AS int) AS FavoriteProductID, CAST(0 AS bit) AS IsFavorite;
        END
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM ' + @qDB + N'.dbo.Product WITH (NOLOCK)
                           WHERE ProductID = @ProductID AND Deleted = ''0'')
            BEGIN
                SELECT ''999'' AS ErrorCode, ''ProductNotFound'' AS Error;
                RETURN;
            END

            /* Eşzamanlı iki toggle yarışırsa unique index ihlalini yut;
               kayıt zaten var demektir, mevcut durum döner. */
            BEGIN TRY
                INSERT INTO ' + @qDB + N'.dbo.FavoriteProduct
                    (CompanyID, ProductID, ProductVariationID, CustomerID, FavoriteTypeID)
                VALUES
                    (@CompanyID, @ProductID, @ProductVariationID, @CustomerID, @FavoriteTypeID);
            END TRY
            BEGIN CATCH
                IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
            END CATCH

            SELECT fp.FavoriteProductID, CAST(1 AS bit) AS IsFavorite
            FROM ' + @qDB + N'.dbo.FavoriteProduct fp WITH (NOLOCK)
            WHERE fp.CompanyID = @CompanyID AND fp.ProductID = @ProductID AND fp.FavoriteTypeID = @FavoriteTypeID;
        END';

        EXEC sp_executesql @SQL, @ParamDef,
            @CompanyID, @ProductID, @ProductVariationID, @CustomerID,
            @FavoriteTypeID, @LanguageCode;
        RETURN;
    END

    /* ================================================================== */
    /* TranType 5 : Carinin favori ProductID listesi (hafif)               */
    /*              Ürün listeleme sırasında IsFavorite merge'i için        */
    /* ================================================================== */
    /* TRANTYPE 5: Carinin favori ProductID listesi. Ürün listelerinde IsFavorite işaretlemek için. */
    IF @TranType = 5
    BEGIN
        SET @SQL = N'
        SELECT fp.ProductID
        FROM ' + @qDB + N'.dbo.FavoriteProduct fp WITH (NOLOCK)
        WHERE fp.CompanyID = @CompanyID
          AND fp.FavoriteTypeID = @FavoriteTypeID;';

        EXEC sp_executesql @SQL, @ParamDef,
            @CompanyID, @ProductID, @ProductVariationID, @CustomerID,
            @FavoriteTypeID, @LanguageCode;
        RETURN;
    END

    /* ================================================================== */
    /* TranType 4 : Carinin tüm favori ürünleri (ürün detaylı)             */
    /* ================================================================== */
    /* TRANTYPE 4: Carinin aktif ve silinmemiş favori ürünlerini detaylı listeler: kod, dile göre ad,
       marka, resim, sıra, eklenme tarihi; yeniden eskiye. ProductLanguage veya Brand tablosu yoksa
       ilgili kolon NULL döner. */
    IF @TranType = 4
    BEGIN
        DECLARE @SelProductName NVARCHAR(200) =
            CASE WHEN @hasProductLanguage = 1 THEN N'pl.ProductName'
                 ELSE N'CAST(NULL AS nvarchar(400))' END;

        DECLARE @JoinProductLanguage NVARCHAR(400) =
            CASE WHEN @hasProductLanguage = 1
                 THEN N'
        LEFT JOIN ' + @qDB + N'.dbo.ProductLanguage pl WITH (NOLOCK)
               ON pl.ProductID = p.ProductID AND pl.LanguageCode = @LanguageCode'
                 ELSE N'' END;

        DECLARE @SelBrandName NVARCHAR(200) =
            CASE WHEN @hasBrand = 1 THEN N'b.Name'
                 ELSE N'CAST(NULL AS nvarchar(200))' END;

        DECLARE @JoinBrand NVARCHAR(400) =
            CASE WHEN @hasBrand = 1
                 THEN N'
        LEFT JOIN ' + @qDB + N'.dbo.Brand b WITH (NOLOCK)
               ON b.BrandID = p.BrandID'
                 ELSE N'' END;

        SET @SQL = N'
        SELECT
            fp.FavoriteProductID,
            fp.ProductID,
            fp.ProductVariationID,
            p.ProductCode,
            ' + @SelProductName + N' AS ProductName,
            ' + @SelBrandName + N' AS BrandName,
            ''Product/StoreWideThumbnail/'' + p.ImageUrl AS ImageUrl,
            fp.SortNo,
            fp.CreateDate
        FROM ' + @qDB + N'.dbo.FavoriteProduct fp WITH (NOLOCK)
        INNER JOIN ' + @qDB + N'.dbo.Product p WITH (NOLOCK)
                ON p.ProductID = fp.ProductID
               AND p.Active = ''1'' AND p.Deleted = ''0''' + @JoinProductLanguage + @JoinBrand + N'
        WHERE fp.CompanyID = @CompanyID
          AND fp.FavoriteTypeID = @FavoriteTypeID
        ORDER BY fp.CreateDate DESC;';

        EXEC sp_executesql @SQL, @ParamDef,
            @CompanyID, @ProductID, @ProductVariationID, @CustomerID,
            @FavoriteTypeID, @LanguageCode;
        RETURN;
    END
END
GO

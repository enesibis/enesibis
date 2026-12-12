SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _FrontProcPromotion
   Sepetteki ürünlere promosyon iskontolarını (tip 1-8) uygulayan prosedür. TranType yoktur; tek iş yapar.
   Düzeltilen SQL injection noktaları:
     1) @DBName     : 'USE ' + @DBName ham ekleniyordu ('TShop DELETE X' gibi değerle ikinci komut çalışıyordu)
                      -> QUOTENAME (@DBNameQ).
     2) @CustomerID : NVARCHAR(250) parametre 6 yerde tırnak içine ham ekleniyordu -> tek tırnak kaçışlı (@CustomerIDS).
                      Orijinaldeki NVARCHAR(50)'ye kesme davranışı korunmuştur.
   Dönen sonuç ve yapılan güncellemeler değiştirilmedi.
   ================================================================================================== */
ALTER PROCEDURE [dbo].[_FrontProcPromotion] @DBName SYSNAME
	,@CustomerID NVARCHAR(250)
AS
DECLARE @SQL NVARCHAR(MAX) = ''

/* GÜVENLİK: dinamik SQL'e eklenen girdilerin güvenli karşılıkları.
   @DBNameQ     : USE için QUOTENAME'li DB adı (baş/son boşluk ve dış köşeli parantez orijinal USE davranışıyla aynı sonuç verecek şekilde temizlenir).
   @CustomerIDS : müşteri numarasının ilk 50 karakteri (orijinaldeki CAST ile aynı), tek tırnakları kaçışlanmış.
   NULL davranışı korunur: girdi NULL ise dinamik SQL orijinaldeki gibi NULL olur ve hiçbir şey çalışmaz. */
DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
IF @DBNameBare LIKE N'[[]%]'
	SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare, 2, LEN(@DBNameBare) - 2), N']]', N']')
DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)
DECLARE @CustomerIDS NVARCHAR(100) = REPLACE(CAST(@CustomerID AS NVARCHAR(50)), N'''', N'''''')

BEGIN
/* ADIM 1 - ÖN KONTROL: sepette kategori bazlı (PromotionDetail.CategoryID) aktif promosyona uyan ürün yoksa çıkılır;
   varsa müşterinin sepetindeki tüm promosyon alanları (PromotionTypeID_, PromotionDiscount, PriceValue) sıfırlanır.
   NOT: Bu kontrol sadece KATEGORİ bazlı promosyonlara bakıyor. Sepette sadece ürün bazlı promosyon (tip 1,2,3,4,6,7)
        varsa prosedür hiçbir şey yapmadan döner. Mantık hatası olabilir; davranış korunmuştur. */
/* ADIM 2 - PROMOSYON DÖNGÜSÜ: sepette tip 5 (kategori/ürün adet aralığı) promosyonu sağlanıyorsa, sepetteki tüm
	   promosyon tipleri cursor ile dolaşılır:
	     Tip 1: adet aralığında iskonto oranı (PromotionDiscount)
	     Tip 2: adet aralığında sabit fiyat (PriceValue), iskonto sıfırlanır
	     Tip 3: satır miktarı MinPriceValue/MaxPriceValue arasındaysa iskonto
	            (NOT: miktar, fiyat alanlarıyla karşılaştırılıyor; muhtemel hata, davranış korunmuştur)
	     Tip 4: adet aralığında iskonto oranı (tip 1 ile aynı mantık)
	     Tip 5: kategori veya ürün toplam adedine göre iskonto (önce kategori, sonra en yüksek değer)
	     Tip 6: aynı promosyondaki ürünlerin TOPLAM adedine göre iskonto
	     Tip 7: _SubProcPromotionProductAdd ile hediye/ek ürün eklenir
	   NOT: Döngü yalnızca tip 5 şartı sağlanınca çalışır; diğer tipler tek başına uygulanmaz. Davranış korunmuştur. */
	SET @SQL = '	USE ' + @DBNameQ + '

	DECLARE @CustomerID NVARCHAR(MAX) = ''' + @CustomerIDS + ''';
	DECLARE @PromotionTypeID INT;


IF NOT EXISTS (
		SELECT TOP 1 1
		FROM cartdetail
		INNER JOIN ProductCategory pc WITH (NOLOCK) ON pc.ProductID = cartdetail.ProductID
		INNER JOIN (
			SELECT pc2.CategoryID
				,SUM(cd3.Quantity) AS TotalQty
			FROM CartDetail cd3 WITH (NOLOCK)
			INNER JOIN ProductCategory pc2 WITH (NOLOCK) ON pc2.ProductID = cd3.ProductID
			WHERE cd3.CustomerID = @CustomerID
				AND ISNULL(cd3.Active, 1) = 1
			GROUP BY pc2.CategoryID
			) cq ON cq.CategoryID = pc.CategoryID
		INNER JOIN PromotionDetail pd WITH (NOLOCK) ON pd.CategoryID = pc.CategoryID
		INNER JOIN Promotions p WITH (NOLOCK) ON p.PromotionID = pd.PromotionID and p.Active = 1
		WHERE cartdetail.CustomerID = @CustomerID
		)
BEGIN
RETURN;
END
ELSE
BEGIN
	UPDATE cartdetail
	SET PromotionTypeID_ = NULL
		,PromotionDiscount = 0
		,PriceValue = 0.000000
	WHERE CustomerID = @CustomerID
END
	/*
		procedure e gelen customerIDye ait sepet için,tüm promosyon tiplerini belirleyip, bu promosyon tipine göre cursor ile döngüye sokuyor.
		amacı promosyon tipine göre sepette bu ürünlerin iskontolarını doğru ve hızlı bir şekilde güncellemek

		NOT: Tip 1, 2, 4 ve 5 için Min/Max Quantity kontrolü satırın kendi miktarı yerine
		ürün bazında SUM(Quantity) (pq alt sorgusu) üzerinden yapılır.
	*/
	IF EXISTS (
			SELECT 1
			FROM CartDetail cd WITH (NOLOCK)
			INNER JOIN ProductCategory pc WITH (NOLOCK) ON pc.ProductID = cd.ProductID
			INNER JOIN (
				SELECT pc2.CategoryID, SUM(cd3.Quantity) AS TotalQty
				FROM CartDetail cd3 WITH (NOLOCK)
				INNER JOIN ProductCategory pc2 WITH (NOLOCK) ON pc2.ProductID = cd3.ProductID
				WHERE cd3.CustomerID = @CustomerID
					AND ISNULL(cd3.Active, 1) = 1
				GROUP BY pc2.CategoryID
			) cq ON cq.CategoryID = pc.CategoryID
			INNER JOIN PromotionDetail pd WITH (NOLOCK) ON pd.CategoryID = pc.CategoryID
			INNER JOIN Promotions p WITH (NOLOCK) ON p.PromotionID = pd.PromotionID
			WHERE cd.CustomerID = @CustomerID
				AND p.Active = 1
				AND p.PromotionTypeID = 5
				AND cq.TotalQty BETWEEN pd.MinQuantity
					AND pd.MaxQuantity
				AND ISNULL(cd.Active, 1) = 1
		
			UNION ALL
		
			SELECT 1
			FROM CartDetail cd WITH (NOLOCK)
			INNER JOIN (
				SELECT ProductID, SUM(Quantity) AS TotalQty
				FROM CartDetail WITH (NOLOCK)
				WHERE CustomerID = @CustomerID
					AND ISNULL(Active, 1) = 1
				GROUP BY ProductID
			) pq ON pq.ProductID = cd.ProductID
			INNER JOIN PromotionDetail pd WITH (NOLOCK) ON pd.ProductID = cd.ProductID
			INNER JOIN Promotions p WITH (NOLOCK) ON p.PromotionID = pd.PromotionID
			WHERE cd.CustomerID = @CustomerID
				AND p.Active = 1
				AND p.PromotionTypeID = 5
				AND pq.TotalQty BETWEEN pd.MinQuantity
					AND pd.MaxQuantity
				AND ISNULL(cd.Active, 1) = 1
			)
	BEGIN
'
	SET @SQL += 
		'	

		DECLARE promotion_cursor CURSOR
		FOR
		SELECT DISTINCT p.PromotionTypeID
		FROM (
			
			SELECT pd.PromotionID, cd.Active
			FROM CartDetail cd WITH (NOLOCK)
			INNER JOIN ProductCategory pc WITH (NOLOCK) ON pc.ProductID = cd.ProductID
			INNER JOIN PromotionDetail pd WITH (NOLOCK) ON pd.CategoryID = pc.CategoryID
			WHERE cd.CustomerID = @CustomerID
			  AND ISNULL(cd.Active, 1) = 1

			UNION ALL

			
			SELECT pd.PromotionID, cd.Active
			FROM CartDetail cd WITH (NOLOCK)
			INNER JOIN PromotionDetail pd WITH (NOLOCK) ON pd.ProductID = cd.ProductID
			WHERE cd.CustomerID = @CustomerID
			  AND ISNULL(cd.Active, 1) = 1
		) sub
		INNER JOIN Promotions p WITH (NOLOCK) ON p.PromotionID = sub.PromotionID
		WHERE p.Active = 1

		OPEN promotion_cursor;

		FETCH NEXT
		FROM promotion_cursor
		INTO @PromotionTypeID;

		WHILE @@FETCH_STATUS = 0
		BEGIN
			IF @PromotionTypeID = 1
			BEGIN
				UPDATE cd
				SET PromotionTypeID_ = p.PromotionTypeID
					,cd.PromotionDiscount = pd.PromotionValue
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
					AND cd.CustomerID = @CustomerID
				INNER JOIN (
					SELECT ProductID, SUM(Quantity) AS TotalQty
					FROM CartDetail WITH (NOLOCK)
					WHERE CustomerID = @CustomerID
						AND ISNULL(Active, 1) = 1
					GROUP BY ProductID
				) pq ON pq.ProductID = cd.ProductID
				WHERE p.Active = 1
					AND p.PromotionTypeID = 1
					AND pq.TotalQty BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND isnull(cd.Active,1)=1
'
	SET @SQL += 
		'					
			END
			ELSE IF @PromotionTypeID = 2
			BEGIN
				UPDATE cd
				SET PromotionTypeID_ = p.PromotionTypeID
					,cd.PriceValue = pd.PromotionValue
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
					AND cd.CustomerID = @CustomerID
				INNER JOIN (
					SELECT ProductID, SUM(Quantity) AS TotalQty
					FROM CartDetail WITH (NOLOCK)
					WHERE CustomerID = @CustomerID
						AND ISNULL(Active, 1) = 1
					GROUP BY ProductID
				) pq ON pq.ProductID = cd.ProductID
				WHERE p.Active = 1
					AND p.PromotionTypeID = 2
					AND pq.TotalQty BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND isnull(cd.Active,1)=1
					;

				UPDATE cd
				SET cd.PromotionDiscount = 0
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
					AND cd.CustomerID = @CustomerID
				INNER JOIN (
					SELECT ProductID, SUM(Quantity) AS TotalQty
					FROM CartDetail WITH (NOLOCK)
					WHERE CustomerID = @CustomerID
						AND ISNULL(Active, 1) = 1
					GROUP BY ProductID
				) pq ON pq.ProductID = cd.ProductID
				WHERE p.Active = 1
					AND p.PromotionTypeID = 2
					AND pq.TotalQty BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND isnull(cd.Active,1)=1
					;

			END
			ELSE IF @PromotionTypeID = 3
			BEGIN
				UPDATE cd
				SET PromotionTypeID_ = promotiontypeID
					,cd.PromotionDiscount = pd.PromotionValue
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
					AND cd.CustomerID = @CustomerID
				WHERE p.Active = 1
					AND PromotionTypeID = 3
					AND cd.Quantity BETWEEN pd.MinPriceValue
						AND pd.MaxPriceValue
					AND isnull(cd.Active,1)=1
					
			END
			ELSE IF @PromotionTypeID = 4
			BEGIN
				UPDATE cd
				SET PromotionTypeID_ = p.PromotionTypeID
					,cd.PromotionDiscount = pd.PromotionValue
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
					AND cd.CustomerID = @CustomerID
				INNER JOIN (
					SELECT ProductID, SUM(Quantity) AS TotalQty
					FROM CartDetail WITH (NOLOCK)
					WHERE CustomerID = @CustomerID
						AND ISNULL(Active, 1) = 1
					GROUP BY ProductID
				) pq ON pq.ProductID = cd.ProductID
				WHERE p.Active = 1
					AND p.PromotionTypeID = 4
					AND pq.TotalQty BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND isnull(cd.Active,1)=1
					;
			END'
	SET @SQL += 
		' ELSE IF @PromotionTypeID = 5
			BEGIN
			;WITH CombinedPromotions
			AS (
				SELECT cd.ID
					,p.PromotionTypeID
					,pd.PromotionValue
					,1 AS PromType 
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN ProductCategory pc(NOLOCK) ON pc.CategoryID = pd.CategoryID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pc.ProductID
				INNER JOIN (
					SELECT pc2.CategoryID, SUM(cd3.Quantity) AS TotalQty
					FROM CartDetail cd3 WITH (NOLOCK)
					INNER JOIN ProductCategory pc2 WITH (NOLOCK) ON pc2.ProductID = cd3.ProductID
					WHERE cd3.CustomerID = @CustomerID
						AND ISNULL(cd3.Active, 1) = 1
					GROUP BY pc2.CategoryID
				) cq ON cq.CategoryID = pc.CategoryID
				WHERE p.Active = 1
					AND p.PromotionTypeID = 5
					AND cd.CustomerID = @CustomerID
					AND cq.TotalQty BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND ISNULL(cd.Active, 1) = 1
	
				UNION
	
				SELECT cd.ID
					,p.PromotionTypeID
					,pd.PromotionValue
					,2 AS PromType 
				FROM PromotionDetail pd(NOLOCK)
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
				INNER JOIN (
					SELECT ProductID, SUM(Quantity) AS TotalQty
					FROM CartDetail WITH (NOLOCK)
					WHERE CustomerID = @CustomerID
						AND ISNULL(Active, 1) = 1
					GROUP BY ProductID
				) pq ON pq.ProductID = cd.ProductID
				WHERE p.Active = 1
					AND p.PromotionTypeID = 5
					AND cd.CustomerID = @CustomerID
					AND pq.TotalQty BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND ISNULL(cd.Active, 1) = 1
				)
				,RankedPromotions
			AS (
				SELECT ID
					,PromotionTypeID
					,PromotionValue
					,ROW_NUMBER() OVER (
						PARTITION BY ID ORDER BY PromType ASC
							,PromotionValue DESC 
						) AS RowNum
				FROM CombinedPromotions
				)
			UPDATE cd
			SET cd.PromotionTypeID_ = rp.PromotionTypeID
				,cd.PromotionDiscount = rp.PromotionValue
			FROM CartDetail cd
			INNER JOIN RankedPromotions rp ON cd.ID = rp.ID
			WHERE rp.RowNum = 1;

			END
			ELSE IF @PromotionTypeID = 6
			BEGIN
				WITH PromotionGroup
				AS (
					SELECT pd.MinQuantity
						,pd.MaxQuantity
						,p.PromotionID
						,SUM(cd.Quantity) Quantity
					FROM PromotionDetail pd(NOLOCK)
					INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
					INNER JOIN CartDetail cd(NOLOCK) ON cd.ProductID = pd.ProductID
						AND cd.CustomerID = @CustomerID
					WHERE p.Active = 1
						AND PromotionTypeID = 6
						AND isnull(cd.Active,1)=1
					GROUP BY pd.MinQuantity
						,pd.MaxQuantity
						,p.PromotionID
					)
				UPDATE cd
				SET PromotionTypeID_ = promotiontypeID
					,cd.PromotionDiscount = pd.PromotionValue
				FROM CartDetail cd(NOLOCK)
				INNER JOIN PromotionDetail pd(NOLOCK) ON cd.ProductID = pd.ProductID
					AND cd.CustomerID = @CustomerID
				INNER JOIN Promotions p(NOLOCK) ON pd.PromotionID = p.PromotionID
				INNER JOIN PromotionGroup pg ON pg.PromotionID = p.PromotionID
				WHERE p.Active = 1
					AND PromotionTypeID = 6
					AND pg.Quantity BETWEEN pd.MinQuantity
						AND pd.MaxQuantity
					AND isnull(cd.Active,1)=1
					
			END

			ELSE IF @PromotionTypeID = 7
			BEGIN
				exec _SubProcPromotionProductAdd @customerID = '''+ @CustomerIDS +'''
			END

			FETCH NEXT
			FROM promotion_cursor
			INTO @PromotionTypeID;
		END

		CLOSE promotion_cursor;

		DEALLOCATE promotion_cursor;
	END

	'

	/* ADIM 3 - TİP 8 (SEPET TOPLAMI): sepetin KDV'li toplam tutarı bir tip 8 promosyonunun Min/Max aralığına girerse
	   müşterinin tüm sepet satırlarına o iskonto, girmezse NULL yazılır. b2bnukrotech için toplam, müşteri iskontosu
	   düşülerek ayrı hesaplanır.
	   NOT: PromotionDetail, LEFT JOIN'de promosyon tipi/aktiflik filtresi olmadan bağlanıyor; aralığa uyan başka tipte
	        bir detay satırı da eşleşebilir ve birden fazla eşleşmede hangi değerin yazılacağı belirsizdir. Davranış korunmuştur. */
	SET @SQL += 
	'
IF EXISTS (
		SELECT TOP 1 1
		FROM Promotions P
		INNER JOIN PromotionDetail PD ON P.PromotionID = PD.PromotionID
			AND P.PromotionTypeID = 8
			and P.Active = 1
		)
BEGIN
UPDATE CD_Target
SET CD_Target.PromotionDiscount = CASE 
    WHEN CD_Total.TOTAL BETWEEN PD.MinQuantity AND PD.MaxQuantity THEN PD.PromotionValue
    ELSE NULL 
END
FROM CartDetail CD_Target
INNER JOIN Customer C ON C.CustomerID = CD_Target.CustomerID
	AND C.CustomerID = '''+ @CustomerIDS +'''
CROSS JOIN ( '


/*
MUSTAFA

NUKROTECH ÖZEL İSTEK ÜZERİNE KURULDU.
DAHA SONRASINDA PARAMETRE İLE DÜZELTİLECEK

*/	
IF @DBName = 'b2bnukrotech'	
BEGIN
SET @SQL += '	
	
SELECT SUM(TOTAL) as TOTAL
FROM (
	SELECT /*SUM(Quantity * PriceTable2.Price * (PR2.TaxRatio) / 100) + SUM(Quantity * PriceTable2.Price) TOTAL*/
		cd2.ProductID
		,SUM(Quantity * PriceTable2.Price) * (1.0 - (ISNULL(C2.Discount, 0) / 100.0)) * (1.0 + (ISNULL(sum(PR2.TaxRatio), 0) / 100.0)) TOTAL
	FROM CartDetail CD2
	INNER JOIN Product PR2 ON PR2.ProductID = CD2.ProductID
	INNER JOIN Customer C2 ON C2.CustomerID = CD2.CustomerID
		AND C2.CustomerID = '''+ @CustomerIDS +'''
	INNER JOIN Price PriceTable2 ON CD2.PriceID = PriceTable2.PriceID
		AND C2.CustomerGroupID = PriceTable2.CustomerGroupID
	GROUP BY C2.Discount
		,PR2.TaxRatio
		,cd2.ProductID
	) a
 '

END
ELSE
BEGIN
SET @SQL += '	
	SELECT SUM(Quantity * PriceTable2.Price * (PR2.TaxRatio) / 100) + SUM(Quantity * PriceTable2.Price) TOTAL
	FROM CartDetail CD2
	INNER JOIN Product PR2 ON PR2.ProductID = CD2.ProductID
	INNER JOIN Customer C2 ON C2.CustomerID = CD2.CustomerID
		AND C2.CustomerID = '''+ @CustomerIDS +'''
	INNER JOIN Price PriceTable2 ON CD2.PriceID = PriceTable2.PriceID
		AND C2.CustomerGroupID = PriceTable2.CustomerGroupID '
END


SET @SQL += ' ) CD_Total
LEFT JOIN PromotionDetail PD ON CD_Total.TOTAL BETWEEN PD.MinQuantity AND PD.MaxQuantity
LEFT JOIN Promotions P ON P.PromotionID = PD.PromotionID 
	AND P.PromotionTypeID = 8
	AND P.Active = 1
WHERE CD_Target.CustomerID = '''+ @CustomerIDS +'''
END

'


	/* NOT: sp_sqlexec belgelenmemiş (undocumented) bir sistem prosedürüdür; EXEC(@SQL) gibi çalışır. Davranış değişmesin diye bırakıldı. */
	EXEC sp_sqlexec @sql
	/* select @SQL */
END
GO